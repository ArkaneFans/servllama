import 'dart:async';

import 'package:servllama/core/models/engine_runtime_state.dart';
import 'package:servllama/core/models/inference_engine.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/models/model_descriptor.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:servllama/core/repositories/local_model_repository.dart';
import 'package:servllama/core/services/engines/inference_engine_adapter.dart';
import 'package:servllama/core/services/llama_cpp_device_probe_service.dart';
import 'package:servllama/core/services/llama_server_control_client.dart';
import 'package:servllama/core/services/llama_server_service.dart';
import 'package:servllama/core/services/server_custom_args_parser.dart';
import 'package:servllama/core/services/server_environment_parser.dart';
import 'package:servllama/core/services/server_launch_args_builder.dart';
import 'package:servllama/core/services/server_launch_settings_loader.dart';

/// Owns one model-specific llama-server HTTP runtime: CPU in a subprocess,
/// OpenCL/Hexagon in a disposable JNI process. Model switches use the same stop/start
/// flow; Android builds do not use llama.cpp's subprocess router.
class LlamaCppEngineAdapter implements InferenceEngineAdapter {
  LlamaCppEngineAdapter({
    LlamaServerProcessService? serverService,
    ServerLaunchSettingsLoader? settingsLoader,
    ServerLaunchArgsBuilder? launchArgsBuilder,
    LocalModelRepository? modelRepository,
    LlamaServerControlClient? controlClient,
    LlamaCppDeviceProbeService? deviceProbeService,
  }) : _serverService = serverService ?? LlamaServerService(),
       _settingsLoader = settingsLoader ?? ServerLaunchSettingsLoader(),
       _launchArgsBuilder =
           launchArgsBuilder ?? const ServerLaunchArgsBuilder(),
       _modelRepository = modelRepository ?? LocalModelRepository(),
       _controlClient = controlClient ?? LlamaServerControlClient(),
       _deviceProbeService = deviceProbeService ?? LlamaCppDeviceProbeService();

  final LlamaServerProcessService _serverService;
  final ServerLaunchSettingsLoader _settingsLoader;
  final ServerLaunchArgsBuilder _launchArgsBuilder;
  final LocalModelRepository _modelRepository;
  final LlamaServerControlClient _controlClient;
  final LlamaCppDeviceProbeService _deviceProbeService;
  bool _cancelRequested = false;

  @override
  InferenceEngine get engine => InferenceEngine.llamaCpp;

  @override
  bool get isRunning => _serverService.isRunning;

  @override
  bool get hasResources => _serverService.isRunning;

  @override
  Stream<bool> get runningStateStream => _serverService.runningStateStream;

  @override
  Future<void> prepare() async {
    _serverService.initForegroundTask();
  }

  @override
  Future<EngineStartResult> start({
    required String modelId,
    ServerLaunchSettings? settings,
    required RuntimePhaseCallback onPhase,
  }) async {
    _cancelRequested = false;
    try {
      await prepare();
      final model = await _findModel(modelId);
      _throwIfCancelled();
      settings ??= await _settingsLoader.load();
      _throwIfCancelled();
      final Map<String, String> environment;
      try {
        environment = const ServerEnvironmentParser().parse(
          settings.customEnvironment,
        );
      } on ServerEnvironmentException catch (error) {
        throw EngineAdapterException(
          EngineRuntimeErrorKind.invalidServerEnvironment,
          detail: '${error.line}',
        );
      }
      final selectedBackend = ServerLaunchSettings.llamaCppBackendFromStorage(
        settings.llamaCppBackend.name,
      );
      // CPU must not depend on loading JNI or vendor clients, even for probing.
      final probe = selectedBackend == LlamaCppBackend.cpu
          ? LlamaCppDeviceProbeResult.cpuOnly
          : await _deviceProbeService.probe(
              force: true,
              environment: environment,
            );
      _throwIfCancelled();
      final offloadBackend = probe.resolve(selectedBackend);

      final List<String> launchArgs;
      try {
        launchArgs = _launchArgsBuilder.build(
          settings,
          modelPath: model.storedFilePath,
          modelAlias: model.modelName,
          mmprojPath: model.activeMmprojFilePath,
          offloadBackend: offloadBackend,
          offloadDeviceName: probe.deviceNameFor(offloadBackend),
        );
      } on ServerCustomArgsException catch (error) {
        throw EngineAdapterException(
          EngineRuntimeErrorKind.invalidServerArguments,
          detail: error.reason.name,
        );
      }
      onPhase(RuntimePhase.startingServer);
      final started = await _serverService.startServer(
        args: launchArgs,
        backend: offloadBackend,
        environment: environment,
      );
      _throwIfCancelled();
      if (!started) {
        throw const EngineAdapterException(
          EngineRuntimeErrorKind.serverStartFailed,
        );
      }

      _controlClient.updateBaseUrl('http://127.0.0.1:${settings.port}');

      onPhase(RuntimePhase.loadingModel);
      final ready = await _controlClient.waitUntilReady(
        shouldContinue: () => !_cancelRequested && _serverService.isRunning,
      );
      _throwIfCancelled();
      if (!ready) {
        throw EngineAdapterException(
          _serverService.isRunning
              ? EngineRuntimeErrorKind.modelLoadFailed
              : EngineRuntimeErrorKind.serverStartFailed,
          detail: modelId,
        );
      }

      return EngineStartResult(
        host: settings.host,
        port: settings.port,
        activeModelId: modelId,
        activeModelName: model.modelName,
      );
    } catch (_) {
      if (_serverService.isRunning) {
        await _serverService.stopServer();
      }
      rethrow;
    }
  }

  @override
  Future<void> stop({required RuntimePhaseCallback onPhase}) async {
    if (!_serverService.isRunning) {
      return;
    }
    onPhase(RuntimePhase.stoppingServer);
    final stopped = await _serverService.stopServer();
    if (!stopped) {
      throw const EngineAdapterException(
        EngineRuntimeErrorKind.serverStopFailed,
      );
    }
  }

  @override
  Future<void> cancel({required RuntimePhaseCallback onPhase}) async {
    _cancelRequested = true;
    if (_serverService.isRunning) {
      onPhase(RuntimePhase.stoppingServer);
      await _serverService.stopServer();
    }
  }

  void _throwIfCancelled() {
    if (_cancelRequested) {
      throw const EngineOperationCancelledException();
    }
  }

  Future<ModelDescriptor> _findModel(String modelId) async {
    for (final model in await _modelRepository.listModels()) {
      if (model.modelName == modelId) {
        return model;
      }
    }
    throw EngineAdapterException(
      EngineRuntimeErrorKind.modelLoadFailed,
      detail: modelId,
    );
  }

  @override
  void dispose() {}
}
