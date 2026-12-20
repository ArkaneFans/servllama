import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/services/app_l10n_service.dart';
import 'package:servllama/core/services/foreground_task_service.dart';
import 'package:servllama/core/services/llama_server_environment.dart';
import 'package:servllama/core/services/llama_server_log_redactor.dart';
import 'package:servllama/core/services/llama_server_native_client.dart';
import 'package:servllama/core/services/native_library_dir_service.dart';
import 'package:servllama/core/storage/kv_storage.dart';

abstract interface class LlamaServerProcessService {
  bool get isRunning;

  Stream<bool> get runningStateStream;

  void initForegroundTask();

  Future<bool> startServer({
    List<String>? args,
    LlamaCppBackend backend = LlamaCppBackend.cpu,
    Map<String, String> environment = const {},
  });

  Future<bool> stopServer();
}

class LlamaServerService implements LlamaServerProcessService {
  static final LlamaServerService _instance = LlamaServerService._internal();

  factory LlamaServerService() => _instance;

  LlamaServerService._internal() {
    _nativeStateSubscription = _nativeClient.runningStateStream.listen((
      running,
    ) {
      if (running) {
        _emitRunningState(true);
      } else {
        _scheduleForegroundStop();
      }
    });
  }

  static const String _binaryFileName = 'libllama-server.so';
  static const String _manifestAssetPath =
      'assets/bin/llama_server_manifest.json';

  // Leftovers from the removed assets-based installer; kept only for cleanup.
  static const String _legacyBinaryDirectoryName = 'bin';
  static const String _legacyInstalledVersionPrefKey =
      'server.llama_server_installed_version';

  final KvStorage _kvStorage = KvStorage.instance;
  final AppLogger _logger = AppLogger.instance;
  final NativeLibraryDirService _nativeLibraryDirService =
      NativeLibraryDirService();
  final StreamController<bool> _runningStateController =
      StreamController<bool>.broadcast();
  final AppL10nService _l10nService = AppL10nService.instance;
  final ForegroundTaskService _foregroundTaskService = ForegroundTaskService();
  final LlamaServerNativeClient _nativeClient =
      LlamaServerNativeClient.instance;
  late final StreamSubscription<bool> _nativeStateSubscription;
  Future<void> _foregroundCleanup = Future<void>.value();
  bool _ownsForeground = false;
  bool _foregroundTaskInitialized = false;
  bool _legacyCleanupStarted = false;

  static const Duration _gracefulStopTimeout = Duration(seconds: 3);

  Process? _process;
  bool _isStarting = false;
  bool _lastRunningState = false;

  Stream<String> get logStream => _logger
      .streamFor(LogChannel.server)
      .map((entry) => entry.formattedMessage);
  @override
  Stream<bool> get runningStateStream => _runningStateController.stream;

  @override
  bool get isRunning => _process != null || _nativeClient.hasResources;

  /// llama.cpp version recorded in the bundled version asset.
  Future<String> loadBundledVersion() async {
    final manifestContent = await rootBundle.loadString(_manifestAssetPath);
    final decoded = jsonDecode(manifestContent);
    if (decoded is! Map) {
      throw const FormatException(
        'llama-server manifest must be a JSON object',
      );
    }

    final version = decoded['version']?.toString().trim() ?? '';
    if (version.isEmpty) {
      throw const FormatException(
        'llama-server manifest is missing a non-empty version',
      );
    }
    return version;
  }

  @override
  void initForegroundTask() {
    if (_foregroundTaskInitialized) return;
    _foregroundTaskService.init();
    _foregroundTaskInitialized = true;
  }

  @override
  Future<bool> startServer({
    List<String>? args,
    LlamaCppBackend backend = LlamaCppBackend.cpu,
    Map<String, String> environment = const {},
  }) async {
    if (isRunning || _isStarting) {
      _logger.warning(
        'Server is already running',
        channel: LogChannel.server,
        inMemory: true,
      );
      return false;
    }
    _isStarting = true;

    unawaited(_cleanupLegacyInstall());

    try {
      // A previous exit must finish releasing its notification owner before
      // a successor acquires it. Acquire before native work can exit quickly.
      await _foregroundCleanup;
      _ownsForeground = true;
      final foregroundStarted = await _foregroundTaskService.start(
        notificationTitle:
            _l10nService.current.serverForegroundNotificationTitle,
        notificationText: _l10nService.current.serverForegroundNotificationText,
      );
      if (!foregroundStarted) {
        throw StateError('Server foreground service is unavailable');
      }
      final arguments = args ?? <String>[];
      final logRedactor = LlamaServerLogRedactor(arguments);
      final nativeLibraryDir = await _nativeLibraryDirService
          .getNativeLibraryDir();
      final binaryPath = '$nativeLibraryDir/$_binaryFileName';

      _logger.event(
        'llama.starting',
        channel: LogChannel.server,
        fields: {
          'backend': backend.name,
          'transport': backend == LlamaCppBackend.cpu ? 'process' : 'jni',
          'argument_count': arguments.length,
          'environment_count': environment.length,
        },
      );
      _logger.info(
        'Command: $binaryPath ${arguments.join(' ')}',
        channel: LogChannel.server,
        inMemory: true,
      );

      if (backend != LlamaCppBackend.cpu) {
        final started = await _nativeClient.start(
          backend: backend,
          args: arguments,
          environment: environment,
        );
        if (!isRunning) await _scheduleForegroundStop();
        return started;
      }

      final process = await Process.start(
        binaryPath,
        arguments,
        runInShell: false,
        environment: llamaServerLibraryEnvironment(
          nativeLibraryDir,
          overrides: environment,
        ),
      );

      _process = process;
      _emitRunningState(true);

      process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(
            (line) =>
                _handleProcessOutput(logRedactor.redact(line), isError: false),
            onError: (Object error) => _logger.warning(
              'Failed to read server stdout',
              channel: LogChannel.server,
              inMemory: true,
              error: error,
            ),
          );
      process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(
            (line) =>
                _handleProcessOutput(logRedactor.redact(line), isError: true),
            onError: (Object error) => _logger.warning(
              'Failed to read server stderr',
              channel: LogChannel.server,
              inMemory: true,
              error: error,
            ),
          );
      process.exitCode.then((code) async {
        // A stale handler from a previous run must not touch the state of a
        // server that was restarted in the meantime.
        if (_process != process) {
          return;
        }
        _logger.info(
          'Server exited with code: $code',
          channel: LogChannel.server,
          inMemory: true,
        );
        _process = null;
        await _scheduleForegroundStop();
      });

      _logger.info(
        'Server started successfully, PID: ${process.pid}',
        channel: LogChannel.server,
        inMemory: true,
      );
      return true;
    } catch (error) {
      _logger.event(
        'llama_server_start_failed',
        channel: LogChannel.server,
        level: LogLevel.error,
        fields: {
          ...AppLogger.errorFields(error),
          if (error is ProcessException) 'os_error': error.errorCode,
        },
      );
      if (isRunning) {
        await stopServer();
      } else {
        await _scheduleForegroundStop();
      }

      return false;
    } finally {
      _isStarting = false;
    }
  }

  Future<void> _cleanupLegacyInstall() async {
    if (_legacyCleanupStarted) {
      return;
    }
    _legacyCleanupStarted = true;

    try {
      final supportDir = await getApplicationSupportDirectory();
      final legacyDir = Directory(
        '${supportDir.path}/$_legacyBinaryDirectoryName',
      );
      if (await legacyDir.exists()) {
        await legacyDir.delete(recursive: true);
        _logger.info(
          'Removed legacy llama-server install directory',
          channel: LogChannel.server,
          inMemory: true,
        );
      }
      await _kvStorage.remove(_legacyInstalledVersionPrefKey);
    } catch (error) {
      _logger.warning(
        'Failed to clean up legacy llama-server install',
        channel: LogChannel.server,
        inMemory: true,
        error: error,
      );
    }
  }

  void _handleProcessOutput(String line, {required bool isError}) {
    final message = line.trim();
    if (message.isEmpty) return;
    if (isError) {
      _logger.warning(message, channel: LogChannel.server, inMemory: true);
    } else {
      _logger.info(message, channel: LogChannel.server, inMemory: true);
    }
  }

  @override
  Future<bool> stopServer() async {
    if (_nativeClient.hasResources) {
      final stopped = await _nativeClient.stop();
      if (stopped) await _foregroundCleanup;
      return stopped;
    }
    final process = _process;
    if (process == null) {
      _logger.warning(
        'Server is not running',
        channel: LogChannel.server,
        inMemory: true,
      );
      return false;
    }

    _logger.info(
      'Stopping service...',
      channel: LogChannel.server,
      inMemory: true,
    );
    try {
      // Ask for a graceful shutdown first; escalate to SIGKILL if the server
      // does not exit in time. State cleanup (clearing _process, emitting
      // running=false, stopping the foreground service) is owned by the
      // guarded exitCode handler registered in startServer.
      if (!process.kill(ProcessSignal.sigterm)) {
        _logger.warning(
          'Failed to signal server process (SIGTERM)',
          channel: LogChannel.server,
          inMemory: true,
        );
      }
      try {
        await process.exitCode.timeout(_gracefulStopTimeout);
      } on TimeoutException {
        _logger.warning(
          'Server did not exit gracefully, sending SIGKILL',
          channel: LogChannel.server,
          inMemory: true,
        );
        process.kill(ProcessSignal.sigkill);
        await process.exitCode;
      }
      await _foregroundCleanup;
      return true;
    } catch (error) {
      _logger.error(
        'Failed to stop service',
        channel: LogChannel.server,
        inMemory: true,
        error: error,
      );
      // Keep ownership until exitCode confirms termination. Clearing an
      // unknown process here would let speech load over a still-resident LLM.
      return false;
    }
  }

  Future<void> _scheduleForegroundStop() {
    if (_ownsForeground) {
      _ownsForeground = false;
      _foregroundCleanup = _foregroundCleanup.then((_) async {
        await _foregroundTaskService.stop();
      });
    }
    final cleanup = _foregroundCleanup;
    unawaited(cleanup.then((_) => _emitRunningState(isRunning)));
    return cleanup;
  }

  void _emitRunningState(bool isRunning) {
    if (_lastRunningState == isRunning) {
      return;
    }
    _lastRunningState = isRunning;
    _runningStateController.add(isRunning);
  }

  /// Releases the running-state stream. Only meaningful in tests — the
  /// production instance is an app-lifetime singleton.
  void dispose() {
    unawaited(_nativeStateSubscription.cancel());
    _runningStateController.close();
  }
}
