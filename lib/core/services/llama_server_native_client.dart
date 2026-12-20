import 'dart:async';

import 'package:flutter/services.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';

/// Transport for the disposable Android JNI process. Runtime scheduling stays in
/// EngineRuntimeProvider; this client retains ownership until process exit
/// is confirmed, including when a channel request fails or times out.
class LlamaServerNativeClient {
  LlamaServerNativeClient({
    MethodChannel? channel,
    EventChannel? eventChannel,
    Stream<Object?>? events,
    AppLogger? logger,
    int Function()? runIdFactory,
    Duration operationTimeout = const Duration(seconds: 35),
  }) : _channel = channel ?? const MethodChannel(channelName),
       _eventChannel =
           eventChannel ?? const EventChannel('$channelName/events'),
       _events = events,
       _logger = logger ?? AppLogger.instance,
       _runIdFactory = runIdFactory,
       _operationTimeout = operationTimeout;

  static const channelName = 'com.arkanefans.servllama/llama_native';
  static final LlamaServerNativeClient instance = LlamaServerNativeClient();
  static int _nextRunId = DateTime.now().microsecondsSinceEpoch;

  final MethodChannel _channel;
  final EventChannel _eventChannel;
  final Stream<Object?>? _events;
  final AppLogger _logger;
  final int Function()? _runIdFactory;
  final Duration _operationTimeout;
  final _states = StreamController<bool>.broadcast(sync: true);
  StreamSubscription<Object?>? _subscription;
  int? _runId;
  LlamaCppBackend? _backend;

  bool get hasResources => _runId != null;
  Stream<bool> get runningStateStream => _states.stream;

  /// This is a registry query, never a JNI call to CLI --list-devices.
  Future<String> probe({Map<String, String> environment = const {}}) async {
    final output = await _channel.invokeMethod<String>('probe', {
      'environment': Map<String, String>.of(environment),
    });
    if (output == null) throw StateError('JNI probe returned no result');
    return output;
  }

  Future<bool> start({
    required LlamaCppBackend backend,
    required List<String> args,
    Map<String, String> environment = const {},
  }) async {
    if (backend == LlamaCppBackend.cpu) {
      throw ArgumentError.value(backend, 'backend', 'CPU uses a subprocess');
    }
    if (hasResources) return false;
    final id = _runIdFactory?.call() ?? ++_nextRunId;
    _runId = id;
    _backend = backend;
    _states.add(true);
    _subscribe();
    try {
      final reply = await _channel
          .invokeMapMethod<String, Object?>('start', {
            'runId': id,
            'backend': backend.name,
            'args': List<String>.of(args),
            'environment': Map<String, String>.of(environment),
          })
          .timeout(_operationTimeout);
      if (reply == null) throw StateError('JNI start returned no result');
      _applySnapshot(reply, expectedId: id);
      if (reply['accepted'] != true) {
        _logger.event(
          'llama.jni.start_rejected',
          channel: LogChannel.server,
          fields: {'backend': backend.name, 'error': reply['error']},
        );
      }
      // An exit event can arrive before the start response.
      return reply['accepted'] == true && _runId == id;
    } catch (error) {
      _logger.event(
        'llama.jni.start_failed',
        channel: LogChannel.server,
        level: LogLevel.error,
        fields: AppLogger.errorFields(error),
      );
      if (error is MissingPluginException) {
        _clear(id);
      } else {
        await _reconcile(id);
      }
      return false;
    }
  }

  Future<bool> stop() async {
    final id = _runId;
    if (id == null) return true;
    try {
      final reply = await _channel
          .invokeMapMethod<String, Object?>('stop', {'runId': id})
          .timeout(_operationTimeout);
      if (reply == null) throw StateError('JNI stop returned no result');
      _applySnapshot(reply, expectedId: id);
      if (reply['stopped'] != true) {
        _logger.event(
          'llama.jni.stop_pending',
          channel: LogChannel.server,
          level: LogLevel.warning,
          fields: {'error': reply['error']},
        );
      }
      return !hasResources;
    } catch (error) {
      _logger.event(
        'llama.jni.stop_failed',
        channel: LogChannel.server,
        level: LogLevel.warning,
        fields: AppLogger.errorFields(error),
      );
      await _reconcile(id);
      return !hasResources;
    }
  }

  void _subscribe() {
    _subscription ??= (_events ?? _eventChannel.receiveBroadcastStream())
        .listen(
          (event) {
            if (event is! Map || _runId == null) return;
            final id = event['runId'];
            if (id != _runId) return;
            if (event['state'] == 'logs') {
              _handleLogs(event['entries']);
              return;
            }
            if (event['state'] != 'exited') return;
            _logger.event(
              'llama.jni.exited',
              channel: LogChannel.server,
              fields: {
                'backend': _backend?.name,
                'exit_code': event['exitCode'],
              },
            );
            _clear(id as int);
          },
          onError: (Object error) {
            _logger.event(
              'llama.jni.events_failed',
              channel: LogChannel.server,
              level: LogLevel.warning,
              fields: AppLogger.errorFields(error),
            );
            final id = _runId;
            if (id != null) unawaited(_reconcile(id));
          },
        );
  }

  void _handleLogs(Object? entries) {
    if (entries is! List) return;
    for (final entry in entries) {
      if (entry is! Map || entry['message'] is! String) continue;
      final message = entry['message'] as String;
      switch (entry['level']) {
        case 0:
          _logger.debug(message, channel: LogChannel.server, inMemory: true);
        case 2:
          _logger.warning(message, channel: LogChannel.server, inMemory: true);
        case 3:
          _logger.error(message, channel: LogChannel.server, inMemory: true);
        default:
          _logger.info(message, channel: LogChannel.server, inMemory: true);
      }
    }
  }

  void _applySnapshot(Map<Object?, Object?> reply, {required int expectedId}) {
    // A response for an earlier run must not release its successor.
    if (_runId != expectedId) return;
    if (reply['hasResources'] == false) {
      _clear(expectedId);
    } else if (reply['hasResources'] == true && reply['runId'] is int) {
      _runId = reply['runId'] as int;
    } else {
      throw StateError('JNI resource state is unknown');
    }
  }

  Future<void> _reconcile(int id) async {
    try {
      final reply = await _channel
          .invokeMapMethod<String, Object?>('snapshot')
          .timeout(const Duration(seconds: 2));
      if (reply != null) _applySnapshot(reply, expectedId: id);
    } catch (_) {
      // No confirmed cleanup: keep the owner, allowing an explicit stop retry.
    }
  }

  void _clear(int id) {
    if (_runId != id) return;
    _runId = null;
    _backend = null;
    _states.add(false);
  }

  /// Production uses the app-lifetime singleton. Tests may close idle clients.
  Future<void> dispose() async {
    await _subscription?.cancel();
    await _states.close();
  }
}
