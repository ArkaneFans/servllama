import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/services/llama_server_native_client.dart';

class LlamaCppDeviceProbeService {
  LlamaCppDeviceProbeService({
    LlamaServerNativeClient? nativeClient,
    AppLogger? logger,
    Future<String> Function()? runner,
    LlamaCppDeviceProbeResult Function()? resultOverride,
  }) : _logger = logger ?? AppLogger.instance,
       _runner = runner,
       _nativeClient = nativeClient ?? LlamaServerNativeClient.instance,
       _resultOverride = resultOverride;

  static const Duration _timeout = Duration(seconds: 20);

  final AppLogger _logger;
  final Future<String> Function()? _runner;
  final LlamaServerNativeClient _nativeClient;
  Map<String, String>? _cachedEnvironment;
  final LlamaCppDeviceProbeResult Function()? _resultOverride;

  LlamaCppDeviceProbeResult? _cached;

  LlamaCppDeviceProbeResult? get cached => _cached;

  Future<LlamaCppDeviceProbeResult> probe({
    bool force = false,
    Map<String, String> environment = const {},
  }) async {
    final cached = _cached;
    if (!force &&
        cached != null &&
        mapEquals(environment, _cachedEnvironment)) {
      return cached;
    }
    _cachedEnvironment = Map<String, String>.of(environment);
    final override = _resultOverride;
    if (override != null) {
      _cached = override();
      return _cached!;
    }
    try {
      final output =
          await (_runner == null
                  ? _nativeClient.probe(environment: environment)
                  : _runner())
              .timeout(_timeout);
      _logger.debug(
        'llama.cpp JNI device probe:\n$output',
        channel: LogChannel.engine,
        inMemory: true,
      );
      _cached = parseLlamaCppListDevices(output);
      return _cached!;
    } catch (error) {
      _logger.event(
        'llama.jni.probe_failed',
        channel: LogChannel.engine,
        level: LogLevel.warning,
        fields: AppLogger.errorFields(error),
      );
      _cached = LlamaCppDeviceProbeResult(
        error: error is PlatformException
            ? error.code
            : error.runtimeType.toString(),
      );
      return _cached!;
    }
  }
}
