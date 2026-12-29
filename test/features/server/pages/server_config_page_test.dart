import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:servllama/core/models/inference_engine.dart';
import 'package:servllama/core/models/model_descriptor.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:servllama/core/services/llama_cpp_device_probe_service.dart';
import 'package:servllama/core/services/native_library_dir_service.dart';
import 'package:servllama/core/providers/server_config_provider.dart';
import 'package:servllama/core/providers/engine_runtime_provider.dart';
import 'package:servllama/core/repositories/local_model_repository.dart';
import 'package:servllama/core/services/engines/llama_cpp_engine_adapter.dart';

import '../../../support/stub_engine_adapter.dart';
import '../../../support/fake_mnn_backend_service.dart';
import 'package:servllama/core/services/llama_server_service.dart';
import 'package:servllama/core/services/server_launch_settings_loader.dart';
import 'package:servllama/core/storage/kv_storage.dart';
import 'package:servllama/core/storage/server_prefs_keys.dart';
import 'package:servllama/features/server/pages/server_config_page.dart';
import 'package:servllama/shared/widgets/app_message.dart';
import 'package:servllama/shared/widgets/settings_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ServerConfigPage', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets('shows loading first and then renders loaded slider value', (
      tester,
    ) async {
      final kvStorage = KvStorage();
      final loader = _CompleterServerLaunchSettingsLoader();
      final configProvider = ServerConfigProvider(
        kvStorage: kvStorage,
        settingsLoader: loader,
        llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
          resultOverride: () => LlamaCppDeviceProbeResult.cpuOnly,
        ),
      );
      final serverService = _FakeLlamaServerService();
      final serverProvider = EngineRuntimeProvider(
        kvStorage: KvStorage(),
        llamaCppAdapter: LlamaCppEngineAdapter(
          serverService: serverService,
          settingsLoader: _FixedServerLaunchSettingsLoader(
            const ServerLaunchSettings(),
          ),
          modelRepository: _FixedModelStoragePaths('C:\\app\\models'),
        ),
        mnnAdapter: StubEngineAdapter(),
        settingsLoader: _FixedServerLaunchSettingsLoader(
          const ServerLaunchSettings(),
        ),
      );
      addTearDown(() {
        configProvider.dispose();
        serverProvider.dispose();
        serverService.dispose();
      });

      await tester.runAsync(serverProvider.ensureRestored);
      await tester.pumpWidget(
        _TestApp(
          serverProvider: serverProvider,
          child: ServerConfigPage(provider: configProvider),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('上下文长度'), findsNothing);
      expect(find.byType(Slider), findsNothing);

      loader.complete(
        const ServerLaunchSettings(contextSize: 8192, batchSize: 1024),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -800));
      await tester.pumpAndSettle();

      expect(find.text('推理参数'), findsOneWidget);
      expect(find.text('上下文长度'), findsOneWidget);
      expect(find.textContaining('上下文过高可能导致内存不足闪退'), findsOneWidget);
      final contextSlider = tester.widget<Slider>(find.byType(Slider).first);
      expect(contextSlider.value, 8192);
      expect(contextSlider.min, ServerLaunchSettings.minContextSize);
      expect(contextSlider.max, ServerLaunchSettings.maxContextSize);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is TextField && widget.controller?.text == '8192',
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows MNN backends without llama inference controls', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        ServerPrefsKeys.embeddingMode: true,
        ServerPrefsKeys.cacheTypeK: 'q8_0',
        ServerPrefsKeys.customArgs: '--port 9001',
      });
      final kvStorage = KvStorage();
      final backendService = FakeMnnBackendService();
      addTearDown(backendService.dispose);
      final configProvider = ServerConfigProvider(
        kvStorage: kvStorage,
        mnnBackendService: backendService,
        llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
          resultOverride: () => LlamaCppDeviceProbeResult.cpuOnly,
        ),
      );
      final serverService = _FakeLlamaServerService();
      final serverProvider = EngineRuntimeProvider(
        kvStorage: KvStorage(),
        llamaCppAdapter: LlamaCppEngineAdapter(
          serverService: serverService,
          settingsLoader: _FixedServerLaunchSettingsLoader(
            const ServerLaunchSettings(),
          ),
          modelRepository: _FixedModelStoragePaths('C:\\app\\models'),
        ),
        mnnAdapter: StubEngineAdapter(),
        settingsLoader: _FixedServerLaunchSettingsLoader(
          const ServerLaunchSettings(),
        ),
      );
      addTearDown(() {
        configProvider.dispose();
        serverProvider.dispose();
        serverService.dispose();
      });

      await tester.runAsync(
        () => serverProvider.switchEngine(InferenceEngine.mnn),
      );
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(serverProvider.ensureRestored);
      await tester.pumpWidget(
        _TestApp(
          serverProvider: serverProvider,
          child: ServerConfigPage(provider: configProvider),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MNN'), findsOneWidget);
      expect(find.text('MNN 推理后端'), findsOneWidget);
      expect(find.text('网络与访问'), findsOneWidget);
      expect(find.text('MNN 运行参数'), findsOneWidget);
      expect(find.byKey(const Key('mnn_use_mmap')), findsOneWidget);
      expect(find.byKey(const Key('mnn_precision')), findsOneWidget);
      expect(find.byKey(const Key('mnn_thread_num')), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('网络与访问')).dy,
        lessThan(tester.getTopLeft(find.text('MNN 运行参数')).dy),
      );
      expect(find.text('MNN 推理'), findsNothing);
      expect(find.text('推理后端'), findsNothing);
      expect(find.text('推理参数'), findsNothing);
      expect(find.text('上下文长度'), findsNothing);
      expect(find.byType(SegmentedButton<LlamaLazyMode>), findsNothing);
      expect(configProvider.embeddingMode, isTrue);
      expect(
        find.byKey(const Key('server_config_embedding_mode')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('server_config_embedding_pooling')),
        findsNothing,
      );
      expect(find.byKey(const Key('server_config_cache_type_k')), findsNothing);
      expect(find.byKey(const Key('server_config_cache_type_v')), findsNothing);
      expect(configProvider.customArgs, '--port 9001');
      expect(find.byKey(const Key('server_config_custom_args')), findsNothing);
      expect(find.text('启动参数'), findsNothing);
      expect(
        find.byKey(const Key('server_config_preview_command')),
        findsNothing,
      );
    });

    testWidgets('lazy read controls follow mmap and preserve the selection', (
      tester,
    ) async {
      final config = ServerConfigProvider(
        kvStorage: KvStorage(),
        llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
          resultOverride: () => LlamaCppDeviceProbeResult.cpuOnly,
        ),
      );
      final runtime = EngineRuntimeProvider(
        kvStorage: KvStorage(),
        llamaCppAdapter: StubEngineAdapter(engine: InferenceEngine.llamaCpp),
        mnnAdapter: StubEngineAdapter(),
      );
      addTearDown(config.dispose);
      addTearDown(runtime.dispose);
      await tester.runAsync(runtime.ensureRestored);
      await tester.pumpWidget(
        _TestApp(
          serverProvider: runtime,
          child: ServerConfigPage(provider: config),
        ),
      );
      await tester.pumpAndSettle();
      final control = find.byType(SegmentedButton<LlamaLazyMode>);
      await tester.scrollUntilVisible(
        control,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('从存储按需读取'), findsOneWidget);
      expect(config.lazyMode, LlamaLazyMode.auto);
      await tester.tap(find.descendant(of: control, matching: find.text('开启')));
      await tester.pumpAndSettle();
      expect(config.lazyMode, LlamaLazyMode.on);
      final mmap = find.text('使用 mmap 内存映射');
      await tester.ensureVisible(mmap);
      await tester.pumpAndSettle();
      await tester.tap(mmap);
      await tester.pumpAndSettle();
      expect(control, findsNothing);
      await tester.tap(mmap);
      await tester.pumpAndSettle();
      expect(control, findsOneWidget);
      expect(config.lazyMode, LlamaLazyMode.on);
    });

    testWidgets('saves port changes immediately to server configuration', (
      tester,
    ) async {
      final kvStorage = KvStorage();
      final configProvider = ServerConfigProvider(
        kvStorage: kvStorage,
        llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
          resultOverride: () => LlamaCppDeviceProbeResult.cpuOnly,
        ),
      );
      final serverService = _FakeLlamaServerService();
      final serverProvider = EngineRuntimeProvider(
        kvStorage: KvStorage(),
        llamaCppAdapter: LlamaCppEngineAdapter(
          serverService: serverService,
          settingsLoader: _FixedServerLaunchSettingsLoader(
            const ServerLaunchSettings(),
          ),
          modelRepository: _FixedModelStoragePaths('C:\\app\\models'),
        ),
        mnnAdapter: StubEngineAdapter(),
        settingsLoader: _FixedServerLaunchSettingsLoader(
          const ServerLaunchSettings(),
        ),
      );
      addTearDown(() {
        configProvider.dispose();
        serverProvider.dispose();
        serverService.dispose();
      });

      await tester.runAsync(serverProvider.ensureRestored);
      await tester.pumpWidget(
        _TestApp(
          serverProvider: serverProvider,
          child: ServerConfigPage(provider: configProvider),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('网络与访问'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, '8080'), '9001');
      await tester.pumpAndSettle();

      expect(configProvider.port, 9001);
      expect(await kvStorage.getInt(ServerPrefsKeys.port), 9001);
      // Saves persist the full settings snapshot; untouched fields hold
      // their defaults.
      expect(
        await kvStorage.getString(ServerPrefsKeys.listenMode),
        'localhost',
      );
      expect(await kvStorage.getString(ServerPrefsKeys.apiKey), isEmpty);
      expect(serverProvider.displayAddress, '127.0.0.1:9001');
    });

    testWidgets(
      'saves embedding and cache choices without starting the server',
      (tester) async {
        final kvStorage = KvStorage();
        final configProvider = ServerConfigProvider(
          kvStorage: kvStorage,
          llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
            resultOverride: () => LlamaCppDeviceProbeResult.cpuOnly,
          ),
        );
        final serverService = _FakeLlamaServerService();
        final serverProvider = EngineRuntimeProvider(
          kvStorage: KvStorage(),
          llamaCppAdapter: LlamaCppEngineAdapter(
            serverService: serverService,
            settingsLoader: _FixedServerLaunchSettingsLoader(
              const ServerLaunchSettings(),
            ),
            modelRepository: _FixedModelStoragePaths('C:\\app\\models'),
          ),
          mnnAdapter: StubEngineAdapter(),
          settingsLoader: _FixedServerLaunchSettingsLoader(
            const ServerLaunchSettings(),
          ),
        );
        addTearDown(() {
          configProvider.dispose();
          serverProvider.dispose();
          serverService.dispose();
        });
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.runAsync(serverProvider.ensureRestored);
        await tester.pumpWidget(
          _TestApp(
            serverProvider: serverProvider,
            child: ServerConfigPage(provider: configProvider),
          ),
        );
        await tester.pumpAndSettle();

        final modeTile = find.byKey(const Key('server_config_embedding_mode'));
        await tester.scrollUntilVisible(
          modeTile,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('向量启用'), findsOneWidget);
        expect(find.text('控制是否支持向量模型服务'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('使用 mmap 内存映射')).dy,
          lessThan(tester.getTopLeft(modeTile).dy),
        );
        expect(
          tester
              .widget<SettingsSection>(
                find.ancestor(
                  of: modeTile,
                  matching: find.byType(SettingsSection),
                ),
              )
              .title,
          '高级',
        );
        expect(
          find.byKey(const Key('server_config_embedding_pooling')),
          findsNothing,
        );

        final modeSwitch = find.descendant(
          of: modeTile,
          matching: find.byType(Switch),
        );
        await tester.tap(modeSwitch);
        await tester.pumpAndSettle();
        expect(configProvider.embeddingMode, isTrue);
        expect(await kvStorage.getBool(ServerPrefsKeys.embeddingMode), isTrue);
        expect(
          find.byKey(const Key('server_config_embedding_pooling')),
          findsOneWidget,
        );

        await _selectServerDropdown<EmbeddingPooling>(
          tester,
          'server_config_embedding_pooling',
          'last',
        );
        expect(configProvider.embeddingPooling, EmbeddingPooling.last);
        expect(
          tester
              .getTopLeft(
                find.byKey(const Key('server_config_embedding_pooling')),
              )
              .dy,
          greaterThan(tester.getBottomLeft(modeTile).dy),
        );
        expect(
          await kvStorage.getString(ServerPrefsKeys.embeddingPooling),
          'last',
        );

        await _selectServerDropdown<KvCacheType>(
          tester,
          'server_config_cache_type_k',
          'q8_0',
        );
        await _selectServerDropdown<KvCacheType>(
          tester,
          'server_config_cache_type_v',
          'q4_0',
        );
        expect(configProvider.cacheTypeK, KvCacheType.q8_0);
        expect(configProvider.cacheTypeV, KvCacheType.q4_0);
        expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeK), 'q8_0');
        expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeV), 'q4_0');
        expect(
          configProvider.flashAttentionMode,
          ServerLaunchSettings.defaultFlashAttentionMode,
        );

        await tester.scrollUntilVisible(
          modeSwitch,
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(modeSwitch);
        await tester.pumpAndSettle();
        expect(configProvider.embeddingMode, isFalse);
        expect(
          find.byKey(const Key('server_config_embedding_pooling')),
          findsNothing,
        );
        await tester.tap(modeSwitch);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DropdownButtonFormField<EmbeddingPooling>>(
                _serverDropdown<EmbeddingPooling>(
                  'server_config_embedding_pooling',
                ),
              )
              .initialValue,
          EmbeddingPooling.last,
        );

        await configProvider.resetToDefaults();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('server_config_embedding_pooling')),
          findsNothing,
        );
        for (final key in [
          'server_config_cache_type_k',
          'server_config_cache_type_v',
        ]) {
          final dropdown = _serverDropdown<KvCacheType>(key);
          await tester.scrollUntilVisible(
            dropdown,
            300,
            scrollable: find.byType(Scrollable).first,
          );
          expect(
            tester
                .widget<DropdownButtonFormField<KvCacheType>>(dropdown)
                .initialValue,
            KvCacheType.f16,
          );
        }
        expect(serverService.startCalls, 0);
        expect(serverProvider.activeEngine, InferenceEngine.llamaCpp);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'restores, saves and validates custom arguments without starting the server',
      (tester) async {
        final launches = <MethodCall>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            launches.add(call);
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        const savedArgs = '  --threads-batch 6\n--ubatch-size 128  ';
        SharedPreferences.setMockInitialValues({
          ServerPrefsKeys.customArgs: savedArgs,
          ServerPrefsKeys.customEnvironment: 'GGML_HEXAGON_POWER_MODE=burst',
        });
        final storage = KvStorage();
        final configProvider = ServerConfigProvider(
          kvStorage: storage,
          llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
            resultOverride: () => LlamaCppDeviceProbeResult.cpuOnly,
          ),
        );
        final serverService = _FakeLlamaServerService();
        final serverProvider = EngineRuntimeProvider(
          kvStorage: KvStorage(),
          llamaCppAdapter: LlamaCppEngineAdapter(
            serverService: serverService,
            settingsLoader: _FixedServerLaunchSettingsLoader(
              const ServerLaunchSettings(),
            ),
            modelRepository: _FixedModelStoragePaths('C:\\app\\models'),
          ),
          mnnAdapter: StubEngineAdapter(),
          settingsLoader: _FixedServerLaunchSettingsLoader(
            const ServerLaunchSettings(),
          ),
        );
        addTearDown(() {
          configProvider.dispose();
          serverProvider.dispose();
          serverService.dispose();
        });
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.runAsync(serverProvider.ensureRestored);
        await tester.pumpWidget(
          _TestApp(
            serverProvider: serverProvider,
            child: ServerConfigPage(provider: configProvider),
          ),
        );
        await tester.pumpAndSettle();
        final setting = find.byKey(const Key('server_config_custom_args'));
        await tester.scrollUntilVisible(
          setting,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final field = find.descendant(
          of: setting,
          matching: find.byType(TextField),
        );
        final input = tester.widget<TextField>(field);
        expect(find.text('自定义启动参数'), findsOneWidget);
        final environmentSetting = find.byKey(
          const Key('server_config_custom_environment'),
        );
        final environmentField = find.descendant(
          of: environmentSetting,
          matching: find.byType(TextField),
        );
        expect(
          tester.getTopLeft(environmentSetting).dy,
          lessThan(tester.getTopLeft(setting).dy),
        );
        expect(
          tester.widget<TextField>(environmentField).controller!.text,
          'GGML_HEXAGON_POWER_MODE=burst',
        );
        await tester.ensureVisible(environmentField);
        await tester.enterText(
          environmentField,
          'GGML_HEXAGON_POWER_MODE=balanced',
        );
        await tester.pumpAndSettle();
        expect(
          configProvider.customEnvironment,
          'GGML_HEXAGON_POWER_MODE=balanced',
        );
        expect(
          await storage.getString(ServerPrefsKeys.customEnvironment),
          configProvider.customEnvironment,
        );
        await tester.enterText(environmentField, 'INVALID');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(environmentField).decoration!.errorText,
          contains('第 1 行'),
        );
        await tester.enterText(
          environmentField,
          'GGML_HEXAGON_POWER_MODE=balanced',
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<SettingsSection>(
                find.ancestor(
                  of: setting,
                  matching: find.byType(SettingsSection),
                ),
              )
              .title,
          '启动参数',
        );
        expect(
          tester.getTopLeft(find.text('日志')).dy,
          lessThan(tester.getTopLeft(find.text('启动参数')).dy),
        );
        expect(
          find.text(
            '可以追加或覆盖页面自动生成的配置参数（模型和网络相关的除外），使用空格或换行分隔，含空格的值请加引号。注意，错误的参数可能导致服务异常。',
          ),
          findsOneWidget,
        );
        expect(find.text('llama.cpp 服务器参数文档'), findsOneWidget);
        final docsLink = find.byKey(
          const Key('server_config_custom_args_docs'),
        );
        await tester.ensureVisible(docsLink);
        final docsDescription = find.text('具体环境变量和启动参数详见：');
        expect(docsDescription, findsOneWidget);
        expect(
          tester.getBottomLeft(field).dy,
          lessThan(tester.getTopLeft(docsDescription).dy),
        );
        expect(
          tester.getBottomLeft(docsDescription).dy,
          lessThanOrEqualTo(tester.getTopLeft(docsLink).dy),
        );
        expect(
          tester.getBottomLeft(docsLink).dy,
          lessThan(
            tester
                .getTopLeft(
                  find.byKey(const Key('server_config_preview_command')),
                )
                .dy,
          ),
        );
        await tester.tap(docsLink);
        await tester.pumpAndSettle();
        expect(
          launches.single.arguments['url'],
          'https://github.com/ggml-org/llama.cpp/tree/master/tools/server',
        );
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        expect(input.controller?.text, savedArgs);
        expect(input.minLines, 3);
        expect(input.maxLines, 6);
        expect(input.autocorrect, isFalse);
        expect(input.smartQuotesType, SmartQuotesType.disabled);
        expect(input.smartDashesType, SmartDashesType.disabled);

        const updated =
            '--ctx-size 16384\n--chat-template-file "/templates/my template.jinja"';
        await tester.enterText(field, updated);
        await tester.pumpAndSettle();
        expect(configProvider.customArgs, updated);
        expect(await storage.getString(ServerPrefsKeys.customArgs), updated);
        expect(tester.widget<TextField>(field).decoration?.errorText, isNull);

        await tester.enterText(field, '--value "unfinished');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(field).decoration?.errorText,
          '请补全未闭合的单引号或双引号。',
        );
        expect(
          await storage.getString(ServerPrefsKeys.customArgs),
          '--value "unfinished',
        );

        await tester.enterText(field, '--port 9001');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(field).decoration?.errorText,
          contains('--port 由应用管理'),
        );
        expect(configProvider.port, 8080);
        expect(serverProvider.displayAddress, '127.0.0.1:8080');

        await tester.enterText(field, '--some-future-option 7');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).decoration?.errorText, isNull);
        await configProvider.resetToDefaults();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller?.text, isEmpty);
        expect(await storage.getString(ServerPrefsKeys.customArgs), isEmpty);
        expect(configProvider.customEnvironment, isEmpty);
        expect(
          await storage.getString(ServerPrefsKeys.customEnvironment),
          isEmpty,
        );
        expect(serverService.startCalls, 0);
        expect(serverProvider.activeModelId, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'previews current launch arguments and copies without starting a model',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          ServerPrefsKeys.apiKey: 'preview-api-key',
          ServerPrefsKeys.lazyMode: 'on',
          ServerPrefsKeys.customEnvironment: 'GGML_HEXAGON_POWER_MODE=balanced',
          ServerPrefsKeys.embeddingMode: true,
          ServerPrefsKeys.embeddingPooling: 'last',
          ServerPrefsKeys.cacheTypeK: 'q8_0',
          ServerPrefsKeys.llamaCppBackend: 'hexagon',
          ServerPrefsKeys.customArgs:
              '--ctx-size 16384\n--chat-template-file "/templates/my template.jinja"',
        });
        final configProvider = ServerConfigProvider(
          kvStorage: KvStorage(),
          modelRepository: _FixedModelStoragePaths(
            '/models',
            mmprojFilePath: '/models/my projector.gguf',
          ),
          nativeLibraryDirService: _FixedNativeLibraryDirService(),
          llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
            resultOverride: () =>
                const LlamaCppDeviceProbeResult(hexagonDeviceName: 'HTP1'),
          ),
        );
        final serverService = _FakeLlamaServerService();
        final serverProvider = EngineRuntimeProvider(
          kvStorage: KvStorage(),
          llamaCppAdapter: LlamaCppEngineAdapter(
            serverService: serverService,
            settingsLoader: _FixedServerLaunchSettingsLoader(
              const ServerLaunchSettings(),
            ),
            modelRepository: _FixedModelStoragePaths('/models'),
          ),
          mnnAdapter: StubEngineAdapter(),
          settingsLoader: _FixedServerLaunchSettingsLoader(
            const ServerLaunchSettings(),
          ),
        );
        addTearDown(() {
          AppMessage.dismiss();
          configProvider.dispose();
          serverProvider.dispose();
          serverService.dispose();
        });
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = call.arguments['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.runAsync(serverProvider.ensureRestored);
        await tester.pumpWidget(
          _TestApp(
            serverProvider: serverProvider,
            child: ServerConfigPage(provider: configProvider),
          ),
        );
        await tester.pumpAndSettle();
        final preview = find.byKey(const Key('server_config_preview_command'));
        await tester.scrollUntilVisible(
          preview,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(preview).dy,
          greaterThan(
            tester
                .getBottomLeft(
                  find.byKey(const Key('server_config_custom_args')),
                )
                .dy,
          ),
        );
        await tester.tap(preview);
        await tester.pumpAndSettle();
        expect(find.text('llama-server 启动命令'), findsOneWidget);
        expect(find.text('根据当前配置和所选模型生成'), findsOneWidget);
        expect(find.text('尚未选择模型，模型路径和名称以占位符显示。'), findsNothing);
        final commandText = find.byKey(const Key('server_config_command_text'));
        expect(
          tester.widget<SelectableText>(commandText).data,
          contains("--model '<model-path>' --alias '<model-name>'"),
        );
        await tester.tap(find.text('关闭').last);
        await tester.pumpAndSettle();

        await tester.runAsync(() => serverProvider.selectModel('test-model'));
        await tester.tap(preview);
        await tester.pumpAndSettle();
        final command = tester.widget<SelectableText>(commandText).data!;
        expect(
          command,
          startsWith(
            "GGML_HEXAGON_POWER_MODE=balanced '/native libs/libllama-server.so' --host ",
          ),
        );
        expect(command, contains('--model /models/test-model/model.gguf'));
        expect(command, contains('--alias test-model'));
        expect(command, contains("--mmproj '/models/my projector.gguf'"));
        expect(command, contains('--embeddings --pooling last'));
        expect(command, contains('--cache-type-k q8_0 --cache-type-v f16'));
        expect(command, contains('--load-mode mmap --lazy-mode on'));
        expect(command, contains('--override-tensor per_layer_token_embd=CPU'));
        expect(command, contains('--api-key preview-api-key'));
        expect(command, contains('--device HTP1 -ngl'));
        expect(
          command.indexOf('--ctx-size 4096'),
          lessThan(command.lastIndexOf('--ctx-size 16384')),
        );
        expect(
          command,
          endsWith(
            "--ctx-size 16384 --chat-template-file '/templates/my template.jinja'",
          ),
        );
        await tester.tap(find.byKey(const Key('server_config_copy_command')));
        await tester.pumpAndSettle();
        expect(copied, command);
        expect(find.text('启动命令已复制'), findsOneWidget);
        await tester.tap(find.text('关闭').last);
        await tester.pumpAndSettle();

        await configProvider.updateCustomArgs('--value "unfinished');
        await tester.tap(preview);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('server_config_command_dialog')),
          findsNothing,
        );
        expect(find.text('请补全未闭合的单引号或双引号。'), findsWidgets);
        expect(serverService.startCalls, 0);
        expect(serverProvider.selectedModelId, 'test-model');
        expect(serverProvider.activeModelId, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('restores defaults only after confirmation', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        ServerPrefsKeys.listenMode: ServerListenMode.allInterfaces.name,
        ServerPrefsKeys.port: 9000,
        ServerPrefsKeys.apiKey: 'secret',
        ServerPrefsKeys.embeddingMode: true,
        ServerPrefsKeys.embeddingPooling: 'last',
        ServerPrefsKeys.cacheTypeK: 'q8_0',
        ServerPrefsKeys.cacheTypeV: 'q4_0',
        ServerPrefsKeys.customArgs: '--threads-batch 6',
        ServerPrefsKeys.lazyMode: 'on',
      });

      final kvStorage = KvStorage();
      final configProvider = ServerConfigProvider(
        kvStorage: kvStorage,
        llamaCppDeviceProbeService: LlamaCppDeviceProbeService(
          resultOverride: () => LlamaCppDeviceProbeResult.cpuOnly,
        ),
      );
      final serverService = _FakeLlamaServerService();
      final serverProvider = EngineRuntimeProvider(
        kvStorage: KvStorage(),
        llamaCppAdapter: LlamaCppEngineAdapter(
          serverService: serverService,
          settingsLoader: _FixedServerLaunchSettingsLoader(
            const ServerLaunchSettings(),
          ),
          modelRepository: _FixedModelStoragePaths('C:\\app\\models'),
        ),
        mnnAdapter: StubEngineAdapter(),
        settingsLoader: _FixedServerLaunchSettingsLoader(
          const ServerLaunchSettings(),
        ),
      );
      addTearDown(() {
        configProvider.dispose();
        serverProvider.dispose();
        serverService.dispose();
      });

      await tester.runAsync(serverProvider.ensureRestored);
      await tester.pumpWidget(
        _TestApp(
          serverProvider: serverProvider,
          child: ServerConfigPage(provider: configProvider),
        ),
      );
      await tester.pumpAndSettle();

      expect(configProvider.listenMode, ServerListenMode.allInterfaces);
      expect(configProvider.port, 9000);
      expect(serverProvider.displayAddress, '0.0.0.0:9000');

      final restoreDefaultTile = find.widgetWithText(ListTile, '恢复默认配置');
      await tester.scrollUntilVisible(
        restoreDefaultTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(ListView), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(restoreDefaultTile, findsOneWidget);
      await tester.tap(restoreDefaultTile);
      await tester.pumpAndSettle();

      expect(find.text('恢复默认配置'), findsNWidgets(2));
      expect(find.text('所有配置项将恢复默认值，确定继续吗？'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(configProvider.listenMode, ServerListenMode.allInterfaces);
      expect(configProvider.port, 9000);
      expect(await kvStorage.getInt(ServerPrefsKeys.port), 9000);
      expect(configProvider.embeddingMode, isTrue);
      expect(configProvider.cacheTypeK, KvCacheType.q8_0);
      expect(configProvider.customArgs, '--threads-batch 6');
      expect(configProvider.lazyMode, LlamaLazyMode.on);

      await tester.ensureVisible(restoreDefaultTile);
      await tester.tap(restoreDefaultTile);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '恢复默认'));
      await tester.pumpAndSettle();

      expect(configProvider.listenMode, ServerListenMode.localhost);
      expect(configProvider.port, ServerLaunchSettings.defaultPort);
      expect(configProvider.apiKey, isEmpty);
      expect(configProvider.embeddingMode, isFalse);
      expect(configProvider.embeddingPooling, EmbeddingPooling.auto);
      expect(configProvider.cacheTypeK, KvCacheType.f16);
      expect(configProvider.cacheTypeV, KvCacheType.f16);
      expect(configProvider.customArgs, isEmpty);
      expect(configProvider.lazyMode, LlamaLazyMode.auto);
      expect(configProvider.cpuThreads, ServerLaunchSettings.defaultCpuThreads);
      expect(
        configProvider.parallelSlots,
        ServerLaunchSettings.defaultParallelSlots,
      );
      expect(
        await kvStorage.getString(ServerPrefsKeys.listenMode),
        'localhost',
      );
      expect(
        await kvStorage.getInt(ServerPrefsKeys.port),
        ServerLaunchSettings.defaultPort,
      );
      expect(await kvStorage.getString(ServerPrefsKeys.apiKey), isEmpty);
      expect(await kvStorage.getBool(ServerPrefsKeys.embeddingMode), isFalse);
      expect(
        await kvStorage.getString(ServerPrefsKeys.embeddingPooling),
        'auto',
      );
      expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeK), 'f16');
      expect(await kvStorage.getString(ServerPrefsKeys.cacheTypeV), 'f16');
      expect(await kvStorage.getString(ServerPrefsKeys.customArgs), isEmpty);
      expect(
        await kvStorage.getInt(ServerPrefsKeys.cpuThreads),
        ServerLaunchSettings.defaultCpuThreads,
      );
      expect(
        await kvStorage.getInt(ServerPrefsKeys.parallelSlots),
        ServerLaunchSettings.defaultParallelSlots,
      );
      expect(serverProvider.displayAddress, '127.0.0.1:8080');
    });
  });
}

Finder _serverDropdown<T>(String key) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.byType(DropdownButtonFormField<T>),
);

Future<void> _selectServerDropdown<T>(
  WidgetTester tester,
  String key,
  String option,
) async {
  final dropdown = _serverDropdown<T>(key);
  await tester.scrollUntilVisible(
    dropdown,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

class _TestApp extends StatelessWidget {
  const _TestApp({required this.serverProvider, required this.child});

  final EngineRuntimeProvider serverProvider;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<EngineRuntimeProvider>.value(
          value: serverProvider,
        ),
      ],
      child: MaterialApp(home: child),
    );
  }
}

class _FixedServerLaunchSettingsLoader extends ServerLaunchSettingsLoader {
  _FixedServerLaunchSettingsLoader(this.settings);

  final ServerLaunchSettings settings;

  @override
  Future<ServerLaunchSettings> load() async => settings;
}

class _CompleterServerLaunchSettingsLoader extends ServerLaunchSettingsLoader {
  final Completer<ServerLaunchSettings> _completer =
      Completer<ServerLaunchSettings>();

  @override
  Future<ServerLaunchSettings> load() => _completer.future;

  void complete(ServerLaunchSettings settings) {
    _completer.complete(settings);
  }
}

class _FakeLlamaServerService implements LlamaServerService {
  int startCalls = 0;
  final StreamController<bool> _runningStateController =
      StreamController<bool>.broadcast();

  @override
  Stream<String> get logStream => const Stream<String>.empty();

  @override
  Stream<bool> get runningStateStream => _runningStateController.stream;

  @override
  bool get isRunning => false;

  @override
  Future<String> loadBundledVersion() async => 'b9830';

  @override
  void dispose() {
    _runningStateController.close();
  }

  @override
  void initForegroundTask() {}

  @override
  Future<bool> startServer({
    List<String>? args,
    LlamaCppBackend backend = LlamaCppBackend.cpu,
    Map<String, String> environment = const {},
  }) async {
    startCalls++;
    return true;
  }

  @override
  Future<bool> stopServer() async => true;
}

class _FixedModelStoragePaths extends LocalModelRepository {
  _FixedModelStoragePaths(this.modelsDirectoryPath, {this.mmprojFilePath});

  final String modelsDirectoryPath;
  final String? mmprojFilePath;

  @override
  Future<List<ModelDescriptor>> listModels() async => <ModelDescriptor>[
    ModelDescriptor(
      id: 'test-model',
      modelName: 'test-model',
      sizeBytes: 1,
      storedDirectoryPath: '$modelsDirectoryPath/test-model',
      storedFilePath: '$modelsDirectoryPath/test-model/model.gguf',
      mmprojFilePath: mmprojFilePath,
      importedAt: DateTime(2026),
    ),
  ];
}

class _FixedNativeLibraryDirService extends NativeLibraryDirService {
  @override
  Future<String> getNativeLibraryDir() async => '/native libs';
}
