import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mnn_engine/mnn_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/errors/model_operation_exception.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/models/model_descriptor.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:servllama/core/providers/server_config_provider.dart';
import 'package:servllama/core/repositories/local_model_repository.dart';
import 'package:servllama/core/services/app_l10n_service.dart';
import 'package:servllama/core/services/llama_cpp_device_probe_service.dart';
import 'package:servllama/core/services/native_library_dir_service.dart';
import 'package:servllama/core/services/server_custom_args_parser.dart';
import 'package:servllama/core/services/server_launch_settings_loader.dart';
import 'package:servllama/core/storage/kv_storage.dart';
import 'package:servllama/core/storage/server_prefs_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ServerConfigProvider', () {
    test(
      'environment edits preserve drafts, validate lines and reset with server settings',
      () async {
        final storage = KvStorage();
        final provider = ServerConfigProvider(kvStorage: storage);
        addTearDown(provider.dispose);
        const environment =
            'GGML_HEXAGON_POWER_MODE=balanced\nPATH_HINT= /data/my libraries ';
        await provider.updateCustomEnvironment(environment);
        expect(provider.customEnvironment, environment);
        expect(provider.customEnvironmentError, isNull);
        expect(
          await storage.getString(ServerPrefsKeys.customEnvironment),
          environment,
        );
        await provider.updateCustomEnvironment('INVALID');
        expect(provider.customEnvironmentError?.line, 1);
        expect(
          await storage.getString(ServerPrefsKeys.customEnvironment),
          'INVALID',
        );
        await provider.resetToDefaults();
        expect(provider.customEnvironment, isEmpty);
        expect(provider.customEnvironmentError, isNull);
        expect(
          await storage.getString(ServerPrefsKeys.customEnvironment),
          isEmpty,
        );
      },
    );
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      AppL10nService.instance.setLocale(const Locale('en'));
    });

    test(
      'warmup and route await one load; prepared reads preserve edits',
      () async {
        final loader = _BlockingLoadLoader();
        final provider = ServerConfigProvider(settingsLoader: loader);
        final first = provider.ensureLoaded();
        final route = provider.ensureLoaded();
        expect(identical(first, route), isTrue);
        expect(loader.calls, 1);
        loader.pending.complete(const ServerLaunchSettings(port: 9002));
        await Future.wait([first, route]);
        await provider.updatePort(9003);
        await provider.ensureLoaded();
        expect(loader.calls, 1);
        expect(provider.port, 9003);
        provider.dispose();
      },
    );

    test(
      'command preview freezes edits and never probes or changes a model',
      () async {
        final native = _BlockingNativeLibraryDirService();
        final models = _PreviewModelRepository();
        var probes = 0;
        final provider = ServerConfigProvider(
          kvStorage: KvStorage(),
          modelRepository: models,
          nativeLibraryDirService: native,
          llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
            resultOverride: () {
              probes++;
              return LlamaCppDeviceProbeResult.cpuOnly;
            },
          ),
        );
        addTearDown(provider.dispose);
        await provider.updateCustomArgs('--ctx-size 8192');
        final preview = provider.buildLlamaCppCommandPreview('chat');
        await native.requested.future;
        await provider.updateContextSize(16384);
        native.path.complete('/native');
        final command = await preview;
        expect(command, contains('--model /models/chat.gguf --alias chat'));
        expect(command, contains('--ctx-size 4096'));
        expect(command, endsWith('--ctx-size 8192'));
        expect(command, isNot(contains('--mmproj')));
        expect(command, isNot(contains('16384')));
        expect(provider.contextSize, 16384);
        expect(probes, 0);

        await provider.updateCustomArgs('--port 9001');
        await expectLater(
          provider.buildLlamaCppCommandPreview('chat'),
          throwsA(isA<ServerCustomArgsException>()),
        );
        expect(native.calls, 1);
        expect(models.calls, 1);
        await provider.updateCustomArgs('');
        await expectLater(
          provider.buildLlamaCppCommandPreview('deleted'),
          throwsA(isA<ModelOperationException>()),
        );
        expect(native.calls, 1);
        final placeholder = await provider.buildLlamaCppCommandPreview(null);
        expect(
          placeholder,
          contains("--model '<model-path>' --alias '<model-name>'"),
        );
        expect(models.calls, 2);
        expect(probes, 0);
      },
    );

    test('sequential updates accumulate into the persisted snapshot', () async {
      final kvStorage = KvStorage();
      final provider = ServerConfigProvider(kvStorage: kvStorage);

      await provider.updateListenMode(ServerListenMode.allInterfaces);
      await provider.updateApiKey('secret');

      expect(
        await kvStorage.getString(ServerPrefsKeys.listenMode),
        'allInterfaces',
      );
      expect(await kvStorage.getString(ServerPrefsKeys.apiKey), 'secret');
      expect(
        await kvStorage.getInt(ServerPrefsKeys.port),
        ServerLaunchSettings.defaultPort,
      );
      expect(provider.statusText, 'Configuration saved');
    });

    test('embedding and cache settings persist independently', () async {
      final kvStorage = KvStorage();
      final provider = ServerConfigProvider(kvStorage: kvStorage);
      addTearDown(provider.dispose);

      await provider.updateEmbeddingMode(true);
      expect(provider.embeddingMode, isTrue);
      expect(await kvStorage.getBool(ServerPrefsKeys.embeddingMode), isTrue);

      await provider.updateEmbeddingPooling(EmbeddingPooling.last);
      expect(provider.embeddingPooling, EmbeddingPooling.last);
      expect(
        await kvStorage.getString(ServerPrefsKeys.embeddingPooling),
        'last',
      );

      await provider.updateCacheTypeK(KvCacheType.q8_0);
      expect(provider.cacheTypeK, KvCacheType.q8_0);
      expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeK), 'q8_0');

      await provider.updateCacheTypeV(KvCacheType.q4_0);
      expect(provider.cacheTypeK, KvCacheType.q8_0);
      expect(provider.cacheTypeV, KvCacheType.q4_0);
      expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeV), 'q4_0');
      expect(
        provider.flashAttentionMode,
        ServerLaunchSettings.defaultFlashAttentionMode,
      );

      await provider.updateEmbeddingMode(false);
      expect(provider.embeddingMode, isFalse);
      expect(provider.embeddingPooling, EmbeddingPooling.last);
      final restored = await ServerLaunchSettingsLoader(
        kvStorage: kvStorage,
      ).load();
      expect(restored.embeddingMode, isFalse);
      expect(restored.embeddingPooling, EmbeddingPooling.last);
      expect(restored.cacheTypeK, KvCacheType.q8_0);
      expect(restored.cacheTypeV, KvCacheType.q4_0);
    });

    test('resetToDefaults writes default values immediately', () async {
      final kvStorage = KvStorage();
      final provider = ServerConfigProvider(kvStorage: kvStorage);

      await provider.updateListenMode(ServerListenMode.allInterfaces);
      await provider.updatePort(9001);
      await provider.updateApiKey('secret');
      await provider.updateContextSize(8192);
      await provider.updateCpuThreads(8);
      await provider.updateBatchSize(1024);
      await provider.updateParallelSlots(4);
      await provider.updateEmbeddingMode(true);
      await provider.updateEmbeddingPooling(EmbeddingPooling.cls);
      await provider.updateFlashAttentionMode(FlashAttentionMode.auto);
      await provider.updateCacheTypeK(KvCacheType.q8_0);
      await provider.updateCacheTypeV(KvCacheType.q4_0);
      await provider.updateUseMmap(false);
      await provider.updateCustomArgs('--threads-batch 6');
      await provider.updateLogEnabled(false);
      await provider.updateLogLevel(ServerLogLevel.debug);
      await provider.updateMnnUseMmap(true);
      await provider.updateMnnPrecision(MnnPrecision.high);
      await provider.updateMnnThreadNum(7);

      await provider.resetToDefaults();

      expect(provider.listenMode, ServerListenMode.localhost);
      expect(provider.port, ServerLaunchSettings.defaultPort);
      expect(provider.apiKey, isEmpty);
      expect(provider.contextSize, ServerLaunchSettings.defaultContextSize);
      expect(provider.cpuThreads, ServerLaunchSettings.defaultCpuThreads);
      expect(provider.batchSize, ServerLaunchSettings.defaultBatchSize);
      expect(provider.parallelSlots, ServerLaunchSettings.defaultParallelSlots);
      expect(provider.embeddingMode, isFalse);
      expect(provider.embeddingPooling, EmbeddingPooling.auto);
      expect(provider.cacheTypeK, KvCacheType.f16);
      expect(provider.cacheTypeV, KvCacheType.f16);
      expect(
        provider.flashAttentionMode,
        ServerLaunchSettings.defaultFlashAttentionMode,
      );
      expect(provider.useMmap, isTrue);
      expect(provider.customArgs, isEmpty);
      expect(provider.customArgsError, isNull);
      expect(provider.logEnabled, isTrue);
      expect(provider.logLevel, ServerLogLevel.info);
      expect(
        await kvStorage.getString(ServerPrefsKeys.listenMode),
        'localhost',
      );
      expect(
        await kvStorage.getInt(ServerPrefsKeys.port),
        ServerLaunchSettings.defaultPort,
      );
      expect(await kvStorage.getString(ServerPrefsKeys.apiKey), isEmpty);
      expect(
        await kvStorage.getInt(ServerPrefsKeys.contextSize),
        ServerLaunchSettings.defaultContextSize,
      );
      expect(
        await kvStorage.getInt(ServerPrefsKeys.cpuThreads),
        ServerLaunchSettings.defaultCpuThreads,
      );
      expect(
        await kvStorage.getInt(ServerPrefsKeys.batchSize),
        ServerLaunchSettings.defaultBatchSize,
      );
      expect(
        await kvStorage.getInt(ServerPrefsKeys.parallelSlots),
        ServerLaunchSettings.defaultParallelSlots,
      );
      expect(
        await kvStorage.getString(ServerPrefsKeys.flashAttentionMode),
        ServerLaunchSettings.defaultFlashAttentionMode.name,
      );
      expect(await kvStorage.getBool(ServerPrefsKeys.embeddingMode), isFalse);
      expect(
        await kvStorage.getString(ServerPrefsKeys.embeddingPooling),
        'auto',
      );
      expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeK), 'f16');
      expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeV), 'f16');
      expect(await kvStorage.getBool(ServerPrefsKeys.useMmap), isTrue);
      expect(await kvStorage.getString(ServerPrefsKeys.customArgs), isEmpty);
      expect(await kvStorage.getBool(ServerPrefsKeys.logEnabled), isTrue);
      expect(
        await kvStorage.getString(ServerPrefsKeys.logLevel),
        ServerLogLevel.info.name,
      );
      expect(provider.statusText, 'Configuration saved');
    });

    test('thread and parallel updates clamp to 1-8', () async {
      final kvStorage = KvStorage();
      final provider = ServerConfigProvider(kvStorage: kvStorage);

      await provider.updateCpuThreads(0);
      await provider.updateParallelSlots(99);

      expect(provider.cpuThreads, ServerLaunchSettings.minCpuThreads);
      expect(provider.parallelSlots, ServerLaunchSettings.maxParallelSlots);
      expect(
        await kvStorage.getInt(ServerPrefsKeys.cpuThreads),
        ServerLaunchSettings.minCpuThreads,
      );
      expect(
        await kvStorage.getInt(ServerPrefsKeys.parallelSlots),
        ServerLaunchSettings.maxParallelSlots,
      );
    });

    test(
      'custom edits persist raw input and derive validation without rejecting drafts',
      () async {
        final storage = KvStorage();
        final provider = ServerConfigProvider(kvStorage: storage);
        addTearDown(provider.dispose);
        const args = '  --threads-batch 6\n--ubatch-size 128  ';
        await provider.updateCustomArgs(args);
        await provider.updateContextSize(8192);
        expect(provider.customArgs, args);
        expect(provider.customArgsError, isNull);
        expect(await storage.getString(ServerPrefsKeys.customArgs), args);

        await provider.updateCustomArgs('--value "unfinished');
        expect(
          provider.customArgsError?.reason,
          ServerCustomArgsError.unclosedQuote,
        );
        expect(
          await storage.getString(ServerPrefsKeys.customArgs),
          '--value "unfinished',
        );
        await provider.updateCustomArgs('--port 9001');
        expect(
          provider.customArgsError?.reason,
          ServerCustomArgsError.protectedArgument,
        );
        expect(provider.port, ServerLaunchSettings.defaultPort);
        await provider.updateCustomArgs('');
        expect(provider.customArgsError, isNull);
        expect(await storage.getString(ServerPrefsKeys.customArgs), isEmpty);
      },
    );
  });
}

class _BlockingLoadLoader extends ServerLaunchSettingsLoader {
  final pending = Completer<ServerLaunchSettings>();
  int calls = 0;
  @override
  Future<ServerLaunchSettings> load() {
    calls++;
    return pending.future;
  }

  @override
  Future<void> save(ServerLaunchSettings settings) async {}
}

class _BlockingNativeLibraryDirService extends NativeLibraryDirService {
  final requested = Completer<void>();
  final path = Completer<String>();
  int calls = 0;

  @override
  Future<String> getNativeLibraryDir() {
    calls++;
    if (!requested.isCompleted) requested.complete();
    return path.future;
  }
}

class _PreviewModelRepository extends LocalModelRepository {
  int calls = 0;

  @override
  Future<List<ModelDescriptor>> listModels() async {
    calls++;
    return [
      ModelDescriptor(
        id: 'chat-id',
        modelName: 'chat',
        sizeBytes: 1,
        storedDirectoryPath: '/models',
        storedFilePath: '/models/chat.gguf',
        mmprojFilePath: '/models/projector.gguf',
        visionEnabled: false,
        importedAt: DateTime(2026),
      ),
    ];
  }
}
