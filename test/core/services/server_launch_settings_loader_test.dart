import 'package:flutter_test/flutter_test.dart';
import 'package:mnn_engine/mnn_engine.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:servllama/core/services/server_launch_settings_loader.dart';
import 'package:servllama/core/storage/kv_storage.dart';
import 'package:servllama/core/storage/server_prefs_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late KvStorage storage;
  late ServerLaunchSettingsLoader loader;
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    storage = KvStorage();
    loader = ServerLaunchSettingsLoader(kvStorage: storage);
  });

  test(
    'preserves lazy mode and defaults unknown preferences to auto',
    () async {
      expect((await loader.load()).lazyMode, LlamaLazyMode.auto);
      for (final mode in LlamaLazyMode.values) {
        await loader.save(ServerLaunchSettings(lazyMode: mode, useMmap: false));
        final restored = await loader.load();
        expect(restored.lazyMode, mode);
        expect(restored.useMmap, isFalse);
      }
      await storage.setString(ServerPrefsKeys.lazyMode, 'invalid');
      expect((await loader.load()).lazyMode, LlamaLazyMode.auto);
    },
  );

  test('fresh configuration uses the application defaults', () async {
    final settings = await loader.load();
    expect(settings.host, '127.0.0.1');
    expect(settings.port, ServerLaunchSettings.defaultPort);
    expect(settings.apiKey, isEmpty);
    expect(settings.contextSize, ServerLaunchSettings.defaultContextSize);
    expect(settings.cpuThreads, ServerLaunchSettings.defaultCpuThreads);
    expect(settings.embeddingMode, isFalse);
    expect(settings.embeddingPooling, EmbeddingPooling.auto);
    expect(settings.cacheTypeK, KvCacheType.f16);
    expect(settings.cacheTypeV, KvCacheType.f16);
    expect(settings.customArgs, isEmpty);
    expect(settings.customEnvironment, isEmpty);
    expect(settings.mnnBackend, MnnBackend.cpu);
    expect(settings.llamaCppBackend, LlamaCppBackend.cpu);
  });

  test(
    'environment drafts persist verbatim and clearing removes overrides',
    () async {
      const draft =
          'GGML_HEXAGON_POWER_MODE=balanced\nPATH_HINT= /data/my libraries ';
      await loader.save(const ServerLaunchSettings(customEnvironment: draft));
      final restored = await loader.load();
      expect(restored.customEnvironment, draft);
      expect(await storage.getString(ServerPrefsKeys.customEnvironment), draft);
      await loader.save(restored.copyWith(customEnvironment: ''));
      expect((await loader.load()).customEnvironment, isEmpty);
    },
  );

  test(
    'one settings snapshot restores endpoint, inference and logging options',
    () async {
      await loader.save(
        const ServerLaunchSettings(
          listenMode: ServerListenMode.allInterfaces,
          port: 9091,
          apiKey: 'configured-key',
          contextSize: 8192,
          cpuThreads: 6,
          batchSize: 512,
          parallelSlots: 2,
          imageMaxTokens: 768,
          embeddingMode: true,
          embeddingPooling: EmbeddingPooling.last,
          flashAttentionMode: FlashAttentionMode.enabled,
          cacheTypeK: KvCacheType.iq4Nl,
          cacheTypeV: KvCacheType.q4_0,
          useMmap: false,
          customArgs: '--threads-batch 4\n--ubatch-size 128',
          logEnabled: false,
          logLevel: ServerLogLevel.debug,
          llamaCppBackend: LlamaCppBackend.hexagon,
          llamaCppGpuLayers: 32,
          mnnBackend: MnnBackend.opencl,
          mnnUseMmap: true,
          mnnPrecision: MnnPrecision.high,
          mnnThreadNum: 7,
        ),
      );
      final restored = await ServerLaunchSettingsLoader(
        kvStorage: storage,
      ).load();
      expect(restored.host, '0.0.0.0');
      expect(restored.port, 9091);
      expect(restored.apiKey, 'configured-key');
      expect(restored.contextSize, 8192);
      expect(restored.cpuThreads, 6);
      expect(restored.batchSize, 512);
      expect(restored.parallelSlots, 2);
      expect(restored.imageMaxTokens, 768);
      expect(restored.embeddingMode, isTrue);
      expect(restored.embeddingPooling, EmbeddingPooling.last);
      expect(restored.flashAttentionMode, FlashAttentionMode.enabled);
      expect(restored.cacheTypeK, KvCacheType.iq4Nl);
      expect(restored.cacheTypeV, KvCacheType.q4_0);
      expect(restored.useMmap, isFalse);
      expect(restored.customArgs, '--threads-batch 4\n--ubatch-size 128');
      expect(restored.logEnabled, isFalse);
      expect(restored.logLevel, ServerLogLevel.debug);
      expect(restored.llamaCppBackend, LlamaCppBackend.hexagon);
      expect(restored.llamaCppGpuLayers, 32);
      expect(restored.mnnBackend, MnnBackend.opencl);
      expect(restored.mnnUseMmap, isTrue);
      expect(restored.mnnPrecision, MnnPrecision.high);
      expect(restored.mnnThreadNum, 7);
    },
  );

  test('stored configuration is normalized to supported values', () async {
    SharedPreferences.setMockInitialValues({
      ServerPrefsKeys.port: 70000,
      ServerPrefsKeys.apiKey: '  key  ',
      ServerPrefsKeys.contextSize: 1,
      ServerPrefsKeys.cpuThreads: -1,
      ServerPrefsKeys.embeddingPooling: 'none',
      ServerPrefsKeys.cacheTypeK: 'unknown',
      ServerPrefsKeys.cacheTypeV: 'q2_k',
      ServerPrefsKeys.mnnBackend: 'withdrawn',
      ServerPrefsKeys.llamaCppBackend: 'withdrawn',
    });
    final storage = KvStorage();
    final settings = await ServerLaunchSettingsLoader(
      kvStorage: storage,
    ).load();
    expect(settings.port, ServerLaunchSettings.maxPort);
    expect(settings.apiKey, 'key');
    expect(settings.contextSize, ServerLaunchSettings.minContextSize);
    expect(settings.cpuThreads, ServerLaunchSettings.defaultCpuThreads);
    expect(settings.embeddingMode, isFalse);
    expect(settings.embeddingPooling, EmbeddingPooling.auto);
    expect(settings.cacheTypeK, KvCacheType.f16);
    expect(settings.cacheTypeV, KvCacheType.f16);
    expect(settings.mnnBackend, MnnBackend.cpu);
    expect(settings.llamaCppBackend, LlamaCppBackend.cpu);
    expect(await storage.getString(ServerPrefsKeys.mnnBackend), 'cpu');
    expect(await storage.getString(ServerPrefsKeys.llamaCppBackend), 'cpu');
  });

  test('disabling embedding mode preserves pooling across reloads', () async {
    await loader.save(
      const ServerLaunchSettings(
        embeddingMode: true,
        embeddingPooling: EmbeddingPooling.mean,
      ),
    );
    final enabled = await loader.load();
    await loader.save(enabled.copyWith(embeddingMode: false));

    final restored = await ServerLaunchSettingsLoader(
      kvStorage: storage,
    ).load();
    expect(restored.embeddingMode, isFalse);
    expect(restored.embeddingPooling, EmbeddingPooling.mean);
  });

  test(
    'preserves raw input, including an unfinished edit, across reloads',
    () async {
      const draft = '  --chat-template-file "unfinished path\n';
      await loader.save(const ServerLaunchSettings(customArgs: draft));
      final restored = await ServerLaunchSettingsLoader(
        kvStorage: storage,
      ).load();
      expect(restored.customArgs, draft);
      await loader.save(restored.copyWith(customArgs: ''));
      expect((await loader.load()).customArgs, isEmpty);
    },
  );

  test('stored llama.cpp OpenCL selection returns to CPU', () async {
    SharedPreferences.setMockInitialValues({
      ServerPrefsKeys.llamaCppBackend: 'opencl',
      ServerPrefsKeys.llamaCppGpuLayers: 32,
      ServerPrefsKeys.contextSize: 8192,
      ServerPrefsKeys.mnnBackend: 'opencl',
    });
    final storage = KvStorage();
    final settings = await ServerLaunchSettingsLoader(
      kvStorage: storage,
    ).load();

    expect(settings.llamaCppBackend, LlamaCppBackend.cpu);
    expect(await storage.getString(ServerPrefsKeys.llamaCppBackend), 'cpu');
    expect(settings.llamaCppGpuLayers, 32);
    expect(settings.contextSize, 8192);
    expect(settings.mnnBackend, MnnBackend.opencl);
    expect(await storage.getString(ServerPrefsKeys.mnnBackend), 'opencl');
  });
}
