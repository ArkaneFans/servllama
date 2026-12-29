import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mnn_engine/mnn_engine.dart';
import 'package:servllama/core/errors/model_operation_exception.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/models/model_descriptor.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:servllama/core/repositories/local_model_repository.dart';
import 'package:servllama/core/services/app_l10n_service.dart';
import 'package:servllama/core/services/engines/mnn_backend_service.dart';
import 'package:servllama/core/services/llama_cpp_device_probe_service.dart';
import 'package:servllama/core/services/native_library_dir_service.dart';
import 'package:servllama/core/services/server_custom_args_parser.dart';
import 'package:servllama/core/services/server_environment_parser.dart';
import 'package:servllama/core/services/server_launch_args_builder.dart';
import 'package:servllama/core/services/server_launch_settings_loader.dart';
import 'package:servllama/core/storage/kv_storage.dart';

class ServerConfigProvider extends ChangeNotifier {
  ServerConfigProvider({
    ServerLaunchSettingsLoader? settingsLoader,
    KvStorage? kvStorage,
    MnnBackendService? mnnBackendService,
    LlamaCppDeviceProbeService? llamaCppDeviceProbeService,
    LocalModelRepository? modelRepository,
    NativeLibraryDirService? nativeLibraryDirService,
  }) : _mnnBackendService = mnnBackendService ?? MnnBackendService(),
       _modelRepository = modelRepository ?? LocalModelRepository(),
       _nativeLibraryDirService =
           nativeLibraryDirService ?? NativeLibraryDirService(),
       _llamaCppDeviceProbeService =
           llamaCppDeviceProbeService ?? LlamaCppDeviceProbeService(),
       _settingsLoader =
           settingsLoader ??
           ServerLaunchSettingsLoader(
             kvStorage: kvStorage ?? KvStorage.instance,
           );

  final ServerLaunchSettingsLoader _settingsLoader;
  final MnnBackendService _mnnBackendService;
  final LlamaCppDeviceProbeService _llamaCppDeviceProbeService;
  final LocalModelRepository _modelRepository;
  final NativeLibraryDirService _nativeLibraryDirService;
  StreamSubscription<MnnBackend?>? _mnnBackendSubscription;
  List<MnnBackendCapability> _mnnCapabilities = const [];
  MnnBackend? _activeMnnBackend;
  bool _loadingMnnBackends = false;
  String? _mnnBackendError;
  int _mnnMmapCacheBytes = 0;
  bool _loadingMnnMmapCache = false;
  bool _clearingMnnMmapCache = false;
  String? _mnnMmapCacheError;
  LlamaCppDeviceProbeResult _llamaCppProbe = LlamaCppDeviceProbeResult.cpuOnly;
  bool _loadingLlamaCppBackends = false;
  bool _llamaCppBackendsResolved = false;
  String? _llamaCppBackendError;

  bool _hasCompletedInitialLoad = false;
  Future<void>? _loadFuture;
  bool _isLoading = false;
  bool _disposed = false;
  String? _statusMessage;

  ServerLaunchSettings _settings = const ServerLaunchSettings();

  bool get hasCompletedInitialLoad => _hasCompletedInitialLoad;
  bool get isLoading => _isLoading;
  String? get statusMessage => _statusMessage;

  ServerListenMode get listenMode => _settings.listenMode;
  int get port => _settings.port;
  String get apiKey => _settings.apiKey;
  int get contextSize => _settings.contextSize;
  int get cpuThreads => _settings.cpuThreads;
  int get batchSize => _settings.batchSize;
  int get parallelSlots => _settings.parallelSlots;
  int get imageMaxTokens => _settings.imageMaxTokens;
  bool get embeddingMode => _settings.embeddingMode;
  EmbeddingPooling get embeddingPooling => _settings.embeddingPooling;
  FlashAttentionMode get flashAttentionMode => _settings.flashAttentionMode;
  KvCacheType get cacheTypeK => _settings.cacheTypeK;
  KvCacheType get cacheTypeV => _settings.cacheTypeV;
  bool get useMmap => _settings.useMmap;
  LlamaLazyMode get lazyMode => _settings.lazyMode;
  String get customArgs => _settings.customArgs;
  String get customEnvironment => _settings.customEnvironment;
  ServerEnvironmentException? get customEnvironmentError {
    try {
      const ServerEnvironmentParser().parse(customEnvironment);
      return null;
    } on ServerEnvironmentException catch (error) {
      return error;
    }
  }

  ServerCustomArgsException? get customArgsError {
    try {
      const ServerCustomArgsParser().parse(customArgs);
      return null;
    } on ServerCustomArgsException catch (error) {
      return error;
    }
  }

  bool get logEnabled => _settings.logEnabled;
  ServerLogLevel get logLevel => _settings.logLevel;
  LlamaCppBackend get llamaCppBackend => _settings.llamaCppBackend;
  int get llamaCppGpuLayers => _settings.llamaCppGpuLayers;
  LlamaCppDeviceProbeResult get llamaCppProbe => _llamaCppProbe;
  bool get loadingLlamaCppBackends => _loadingLlamaCppBackends;
  bool get llamaCppBackendsResolved => _llamaCppBackendsResolved;
  String? get llamaCppBackendError => _llamaCppBackendError;
  MnnBackend get mnnBackend => _settings.mnnBackend;
  List<MnnBackendCapability> get mnnCapabilities => _mnnCapabilities;
  MnnBackend? get activeMnnBackend => _activeMnnBackend;
  bool get loadingMnnBackends => _loadingMnnBackends;
  String? get mnnBackendError => _mnnBackendError;
  bool get mnnUseMmap => _settings.mnnUseMmap;
  MnnPrecision get mnnPrecision => _settings.mnnPrecision;
  int get mnnThreadNum => _settings.mnnThreadNum;
  int get mnnMmapCacheBytes => _mnnMmapCacheBytes;
  bool get loadingMnnMmapCache => _loadingMnnMmapCache;
  bool get clearingMnnMmapCache => _clearingMnnMmapCache;
  String? get mnnMmapCacheError => _mnnMmapCacheError;

  String get host => _settings.host;

  String get statusText {
    if (_statusMessage != null && _statusMessage!.isNotEmpty) {
      return _statusMessage!;
    }
    return AppL10nService.instance.current.serverConfigStatusSaved;
  }

  @override
  void dispose() {
    _disposed = true;
    _mnnBackendSubscription?.cancel();
    super.dispose();
  }

  // Saves can complete after the config page (and this page-scoped provider)
  // has been popped; notifying after dispose trips the debug assertion.
  @override
  void notifyListeners() {
    if (_disposed) {
      return;
    }
    super.notifyListeners();
  }

  Future<void> ensureLoaded() =>
      _hasCompletedInitialLoad ? Future.value() : load();

  Future<void> load() =>
      _loadFuture ??= _load().whenComplete(() => _loadFuture = null);

  Future<void> _load() async {
    _isLoading = true;
    _statusMessage = AppL10nService.instance.current.serverConfigStatusLoading;
    notifyListeners();

    try {
      _settings = await _settingsLoader.load();
      _statusMessage = AppL10nService.instance.current.serverConfigStatusLoaded;
    } catch (error) {
      _statusMessage = AppL10nService.instance.current
          .serverConfigStatusLoadFailed(error.toString());
    } finally {
      _hasCompletedInitialLoad = true;
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> resetToDefaults() {
    return _apply(const ServerLaunchSettings());
  }

  Future<void> updateListenMode(ServerListenMode value) {
    return _apply(_settings.copyWith(listenMode: value));
  }

  Future<void> updatePort(int value) {
    return _apply(
      _settings.copyWith(
        port: _clamp(
          value,
          ServerLaunchSettings.minPort,
          ServerLaunchSettings.maxPort,
        ),
      ),
    );
  }

  Future<void> updateApiKey(String value) {
    return _apply(_settings.copyWith(apiKey: value.trim()));
  }

  Future<void> updateContextSize(int value) {
    return _apply(
      _settings.copyWith(
        contextSize: _clamp(
          value,
          ServerLaunchSettings.minContextSize,
          ServerLaunchSettings.maxContextSize,
        ),
      ),
    );
  }

  Future<void> updateCpuThreads(int value) {
    return _apply(
      _settings.copyWith(
        cpuThreads: _clamp(
          value,
          ServerLaunchSettings.minCpuThreads,
          ServerLaunchSettings.maxCpuThreads,
        ),
      ),
    );
  }

  Future<void> updateBatchSize(int value) {
    return _apply(
      _settings.copyWith(
        batchSize: _clamp(
          value,
          ServerLaunchSettings.minBatchSize,
          ServerLaunchSettings.maxBatchSize,
        ),
      ),
    );
  }

  Future<void> updateParallelSlots(int value) {
    return _apply(
      _settings.copyWith(
        parallelSlots: _clamp(
          value,
          ServerLaunchSettings.minParallelSlots,
          ServerLaunchSettings.maxParallelSlots,
        ),
      ),
    );
  }

  Future<void> updateImageMaxTokens(int value) {
    return _apply(
      _settings.copyWith(
        imageMaxTokens: _clamp(
          value,
          ServerLaunchSettings.minImageMaxTokens,
          ServerLaunchSettings.maxImageMaxTokens,
        ),
      ),
    );
  }

  Future<void> updateEmbeddingMode(bool value) {
    return _apply(_settings.copyWith(embeddingMode: value));
  }

  Future<void> updateEmbeddingPooling(EmbeddingPooling value) {
    return _apply(_settings.copyWith(embeddingPooling: value));
  }

  Future<void> updateFlashAttentionMode(FlashAttentionMode value) {
    return _apply(_settings.copyWith(flashAttentionMode: value));
  }

  Future<void> updateCacheTypeK(KvCacheType value) {
    return _apply(_settings.copyWith(cacheTypeK: value));
  }

  Future<void> updateCacheTypeV(KvCacheType value) {
    return _apply(_settings.copyWith(cacheTypeV: value));
  }

  Future<void> updateUseMmap(bool value) {
    return _apply(_settings.copyWith(useMmap: value));
  }

  Future<void> updateLazyMode(LlamaLazyMode value) {
    return _apply(_settings.copyWith(lazyMode: value));
  }

  Future<void> updateCustomEnvironment(String value) =>
      _apply(_settings.copyWith(customEnvironment: value));

  Future<void> updateCustomArgs(String value) {
    return _apply(_settings.copyWith(customArgs: value));
  }

  /// Builds a preview from current edits without starting or probing a process.
  Future<String> buildLlamaCppCommandPreview(String? modelId) async {
    final settings = _settings;
    final probe = _llamaCppProbe;
    final selectedBackend = ServerLaunchSettings.llamaCppBackendFromStorage(
      settings.llamaCppBackend.name,
    );
    final backend = _llamaCppBackendsResolved
        ? probe.resolve(selectedBackend)
        : selectedBackend;
    // Report incomplete drafts before looking up model/platform information.
    const ServerCustomArgsParser().parse(settings.customArgs);
    final environment = const ServerEnvironmentParser().parse(
      settings.customEnvironment,
    );
    ModelDescriptor? model;
    if (modelId != null) {
      model = (await _modelRepository.listModels())
          .where((model) => model.modelName == modelId)
          .firstOrNull;
      if (model == null) {
        throw const ModelOperationException(
          ModelOperationErrorCode.modelNotFound,
        );
      }
    }
    final nativeDir = await _nativeLibraryDirService.getNativeLibraryDir();
    final arguments = const ServerLaunchArgsBuilder().build(
      settings,
      modelPath: model?.storedFilePath ?? '<model-path>',
      modelAlias: model?.modelName ?? '<model-name>',
      mmprojPath: model?.activeMmprojFilePath,
      offloadBackend: backend,
      offloadDeviceName: probe.deviceNameFor(backend),
    );
    return ServerLaunchArgsBuilder.formatCommand(
      '$nativeDir/libllama-server.so',
      arguments,
      environment: environment,
    );
  }

  Future<void> updateLogEnabled(bool value) {
    return _apply(_settings.copyWith(logEnabled: value));
  }

  Future<void> updateLogLevel(ServerLogLevel value) {
    return _apply(_settings.copyWith(logLevel: value));
  }

  Future<void> updateLlamaCppBackend(LlamaCppBackend value) {
    if (!ServerLaunchSettings.supportedLlamaCppBackends.contains(value)) {
      return Future<void>.value();
    }
    if (value == LlamaCppBackend.opencl && !_llamaCppProbe.openclAvailable) {
      return Future<void>.value();
    }
    if (value == LlamaCppBackend.hexagon && !_llamaCppProbe.hexagonAvailable) {
      return Future<void>.value();
    }
    return _apply(_settings.copyWith(llamaCppBackend: value));
  }

  Future<void> updateLlamaCppGpuLayers(int value) {
    return _apply(
      _settings.copyWith(
        llamaCppGpuLayers: _clamp(
          value,
          ServerLaunchSettings.minLlamaCppGpuLayers,
          ServerLaunchSettings.maxLlamaCppGpuLayers,
        ),
      ),
    );
  }

  Future<void> loadLlamaCppBackends({
    bool force = false,
    bool allowNativeProbe = true,
  }) async {
    if (_loadingLlamaCppBackends || _disposed) return;
    if (!allowNativeProbe &&
        (_llamaCppDeviceProbeService.cached == null || force)) {
      return;
    }
    _loadingLlamaCppBackends = true;
    _llamaCppBackendError = null;
    notifyListeners();
    try {
      _llamaCppProbe = await _llamaCppDeviceProbeService.probe(
        force: force,
        environment: const ServerEnvironmentParser().parse(customEnvironment),
      );
      _llamaCppBackendError = _llamaCppProbe.error;
    } catch (error) {
      _llamaCppProbe = LlamaCppDeviceProbeResult.cpuOnly;
      _llamaCppBackendError = error.runtimeType.toString();
      AppLogger.instance.event(
        'llama.jni.probe_failed',
        channel: LogChannel.engine,
        level: LogLevel.warning,
        fields: AppLogger.errorFields(error),
      );
    } finally {
      _loadingLlamaCppBackends = false;
      _llamaCppBackendsResolved = true;
      notifyListeners();
    }
  }

  Future<void> updateMnnUseMmap(bool value) {
    return _apply(_settings.copyWith(mnnUseMmap: value));
  }

  Future<void> updateMnnPrecision(MnnPrecision value) {
    return _apply(_settings.copyWith(mnnPrecision: value));
  }

  Future<void> updateMnnThreadNum(int value) {
    return _apply(
      _settings.copyWith(
        mnnThreadNum: _clamp(
          value,
          ServerLaunchSettings.minMnnThreadNum,
          ServerLaunchSettings.maxMnnThreadNum,
        ),
      ),
    );
  }

  Future<void> updateMnnBackend(MnnBackend value) {
    if (!ServerLaunchSettings.supportedMnnBackends.contains(value)) {
      return Future<void>.value();
    }
    if (value != MnnBackend.cpu &&
        !_mnnCapabilities.any(
          (item) => item.backend == value && item.available,
        )) {
      return Future<void>.value();
    }
    return _apply(_settings.copyWith(mnnBackend: value));
  }

  Future<void> loadMnnBackends() async {
    if (_loadingMnnBackends || _disposed) return;
    _loadingMnnBackends = true;
    _mnnBackendError = null;
    notifyListeners();
    _mnnBackendSubscription ??= _mnnBackendService.activeBackendChanges.listen(
      (backend) {
        _activeMnnBackend = backend;
        notifyListeners();
      },
      onError: (Object error) {
        AppLogger.instance.warning(
          'MNN backend events: $error',
          channel: LogChannel.engine,
          inMemory: true,
        );
      },
    );
    try {
      final result = await _mnnBackendService.load();
      _mnnCapabilities = List.unmodifiable(
        result.capabilities.where(
          (item) =>
              ServerLaunchSettings.supportedMnnBackends.contains(item.backend),
        ),
      );
      _activeMnnBackend = result.activeBackend;
    } catch (error) {
      _mnnCapabilities = const [];
      _mnnBackendError = error.toString();
      AppLogger.instance.warning(
        'MNN backend probe failed: $error',
        channel: LogChannel.engine,
        inMemory: true,
      );
    } finally {
      _loadingMnnBackends = false;
      notifyListeners();
    }
  }

  Future<void> loadMnnMmapCache() async {
    if (_loadingMnnMmapCache || _disposed) return;
    _loadingMnnMmapCache = true;
    _mnnMmapCacheError = null;
    notifyListeners();
    try {
      final info = await _mnnBackendService.getMmapCache();
      _mnnMmapCacheBytes = info.sizeBytes;
    } catch (error) {
      _mnnMmapCacheBytes = 0;
      _mnnMmapCacheError = error.toString();
      AppLogger.instance.warning(
        'MNN mmap cache probe failed: $error',
        channel: LogChannel.engine,
        inMemory: true,
      );
    } finally {
      _loadingMnnMmapCache = false;
      notifyListeners();
    }
  }

  Future<bool> clearMnnMmapCache() async {
    if (_clearingMnnMmapCache || _disposed) return false;
    _clearingMnnMmapCache = true;
    _mnnMmapCacheError = null;
    notifyListeners();
    try {
      final info = await _mnnBackendService.clearMmapCache();
      _mnnMmapCacheBytes = 0;
      AppLogger.instance.info(
        'Cleared MNN mmap cache, bytes=${info.sizeBytes}',
        channel: LogChannel.engine,
        inMemory: true,
      );
      return true;
    } catch (error) {
      _mnnMmapCacheError = error.toString();
      AppLogger.instance.warning(
        'MNN mmap cache clear failed: $error',
        channel: LogChannel.engine,
        inMemory: true,
      );
      return false;
    } finally {
      _clearingMnnMmapCache = false;
      notifyListeners();
    }
  }

  /// Applies and persists a settings change. No-ops when nothing changed so
  /// text-field rebuilds don't trigger redundant disk writes.
  Future<void> _apply(ServerLaunchSettings next) async {
    if (_settingsEqual(_settings, next)) {
      return;
    }
    _settings = next;

    _statusMessage = AppL10nService.instance.current.serverConfigStatusSaving;
    notifyListeners();

    try {
      await _settingsLoader.save(_settings);
      _statusMessage = AppL10nService.instance.current.serverConfigStatusSaved;
    } catch (error) {
      _statusMessage = AppL10nService.instance.current
          .serverConfigStatusSaveFailed(error.toString());
    } finally {
      notifyListeners();
    }
  }

  bool _settingsEqual(ServerLaunchSettings a, ServerLaunchSettings b) {
    return a.listenMode == b.listenMode &&
        a.port == b.port &&
        a.apiKey == b.apiKey &&
        a.contextSize == b.contextSize &&
        a.cpuThreads == b.cpuThreads &&
        a.batchSize == b.batchSize &&
        a.parallelSlots == b.parallelSlots &&
        a.imageMaxTokens == b.imageMaxTokens &&
        a.embeddingMode == b.embeddingMode &&
        a.embeddingPooling == b.embeddingPooling &&
        a.flashAttentionMode == b.flashAttentionMode &&
        a.cacheTypeK == b.cacheTypeK &&
        a.cacheTypeV == b.cacheTypeV &&
        a.useMmap == b.useMmap &&
        a.lazyMode == b.lazyMode &&
        a.customArgs == b.customArgs &&
        a.customEnvironment == b.customEnvironment &&
        a.logEnabled == b.logEnabled &&
        a.logLevel == b.logLevel &&
        a.llamaCppBackend == b.llamaCppBackend &&
        a.llamaCppGpuLayers == b.llamaCppGpuLayers &&
        a.mnnBackend == b.mnnBackend &&
        a.mnnUseMmap == b.mnnUseMmap &&
        a.mnnPrecision == b.mnnPrecision &&
        a.mnnThreadNum == b.mnnThreadNum;
  }

  static int _clamp(int value, int min, int max) {
    if (value < min) {
      return min;
    }
    if (value > max) {
      return max;
    }
    return value;
  }
}
