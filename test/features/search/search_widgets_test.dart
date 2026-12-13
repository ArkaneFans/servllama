import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:servllama/core/database/app_database.dart';
import 'package:servllama/core/models/model_asset.dart';
import 'package:servllama/core/repositories/unified_model_repository.dart';
import 'package:servllama/core/storage/kv_storage.dart';
import 'package:servllama/features/assistants/models/assistant.dart';
import 'package:servllama/features/assistants/providers/assistant_provider.dart';
import 'package:servllama/features/assistants/repositories/assistant_repository.dart';
import 'package:servllama/features/search/pages/search_services_page.dart';
import 'package:servllama/features/search/pages/search_service_editor.dart';
import 'package:servllama/features/search/models/search_service_config.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/agent/services/web_search_service.dart';
import '../agent/web_search_test_support.dart';
import 'package:servllama/features/search/providers/search_provider.dart';
import 'package:servllama/features/search/repositories/search_repository.dart';
import 'package:servllama/features/search/widgets/search_picker.dart';
import 'package:servllama/features/search/widgets/search_provider_icon.dart';
import 'package:servllama/l10n/generated/app_localizations.dart';

class _NoModels extends UnifiedModelRepository {
  @override
  Future<List<ModelAsset>> listLlmAssets() async => [];
}

Future<void> _settle(WidgetTester tester, bool Function() complete) async {
  for (var i = 0; i < 100 && !complete(); i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(complete(), true);
  await tester.pumpAndSettle();
}

Widget _app(SearchProvider search, Widget child, {double scale = 1}) =>
    ChangeNotifierProvider.value(
      value: search,
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(body: child),
      ),
    );

void main() {
  testWidgets(
    'editor tests an unsaved configuration without creating chat or service records',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final search = SearchProvider(
        repository: SearchRepository(db, preferences: KvStorage()),
      );
      await search.ensureLoaded();
      final dio = searchTestDio((_, _) => searchHtml(bingSearchFixture));
      final transport = WebSearchService(dio: dio);
      addTearDown(() async {
        search.dispose();
        dio.close();
        await db.close();
      });
      await tester.pumpWidget(
        _app(
          search,
          SearchServiceEditor(
            service: const SearchServiceConfig(
              id: 'draft',
              name: 'Draft',
              provider: WebSearchProvider.bing,
            ),
            searchService: transport,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('search_test_query')),
        'docs',
      );
      await tester.pump();
      await tester.runAsync(() async {
        final action = tester
            .widget<FilledButton>(find.byKey(const Key('search_test_run')))
            .onPressed;
        expect(action, isNotNull);
        await Function.apply(action!, const []);
      });
      await tester.pumpAndSettle();
      expect(find.text('Guide & reference'), findsOneWidget);
      expect(search.services.length, 2);
      await tester.runAsync(() async {
        expect(await db.query('SELECT id FROM messages'), isEmpty);
        expect(await db.query('SELECT id FROM generation_runs'), isEmpty);
        expect(
          await db.query("SELECT id FROM search_services WHERE id='draft'"),
          isEmpty,
        );
      });
    },
  );
  testWidgets(
    'picker persists assistant switch and global provider without changing another assistant',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final preferences = KvStorage();
      final assistantsRepo = AssistantRepository(db, preferences: preferences);
      await assistantsRepo.saveAssistant(const Assistant(id: 'a', name: 'A'));
      await assistantsRepo.saveAssistant(const Assistant(id: 'b', name: 'B'));
      final assistants = AssistantProvider(
        repository: assistantsRepo,
        models: _NoModels(),
      );
      await assistants.load();
      final search = SearchProvider(
        repository: SearchRepository(db, preferences: preferences),
      );
      await search.ensureLoaded();
      addTearDown(() async {
        assistants.dispose();
        search.dispose();
        await db.close();
      });
      await tester.pumpWidget(
        _app(
          search,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showSearchPicker(
                context,
                enabled: assistants.active!.searchEnabled,
                onChanged: (enabled) =>
                    assistants.updateAssistant('a', {'searchEnabled': enabled}),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('search_picker_switch')))
            .value,
        false,
      );
      expect(find.textContaining('此开关'), findsNothing);
      expect(find.byIcon(Icons.radio_button_checked), findsNothing);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);
      final bing = find.byKey(const ValueKey('search_picker_bing'));
      final duckduckgo = find.byKey(const ValueKey('search_picker_duckduckgo'));
      expect(bing, findsNothing);
      expect(duckduckgo, findsNothing);
      expect(search.selectedId, 'bing');
      await tester.tap(find.byKey(const Key('search_picker_switch')));
      await _settle(
        tester,
        () =>
            assistants.assistants.firstWhere((a) => a.id == 'a').searchEnabled,
      );
      expect(bing, findsOneWidget);
      expect(duckduckgo, findsOneWidget);
      expect(
        (tester.widget<ListTile>(bing).leading! as SearchProviderIcon).provider,
        WebSearchProvider.bing,
      );
      expect(tester.widget<ListTile>(bing).selected, true);
      expect(
        tester.element(bing).findAncestorWidgetOfExactType<Material>()!.color,
        Theme.of(tester.element(bing)).colorScheme.primaryContainer,
      );
      await tester.tap(find.byKey(const ValueKey('search_picker_duckduckgo')));
      await _settle(tester, () => search.selectedId == 'duckduckgo');
      expect(search.selectedId, 'duckduckgo');
      expect(
        assistants.assistants.firstWhere((a) => a.id == 'b').searchEnabled,
        false,
      );
      expect(
        assistants.assistants.firstWhere((a) => a.id == 'a').tools,
        isNot(contains('web_search')),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('search_picker_switch')))
            .value,
        true,
      );
      expect(
        (tester.widget<ListTile>(duckduckgo).leading! as SearchProviderIcon)
            .provider,
        WebSearchProvider.duckduckgo,
      );
      expect(tester.widget<ListTile>(duckduckgo).selected, true);
      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey('search_picker_bing')))
            .selected,
        false,
      );
      await tester.tap(find.byKey(const Key('search_picker_switch')));
      await _settle(
        tester,
        () =>
            !assistants.assistants.firstWhere((a) => a.id == 'a').searchEnabled,
      );
      expect(search.selectedId, 'duckduckgo');
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('search_picker_switch')))
            .value,
        false,
      );
      expect(bing, findsNothing);
      expect(duckduckgo, findsNothing);
      await tester.tap(find.byKey(const Key('search_picker_switch')));
      await _settle(
        tester,
        () =>
            assistants.assistants.firstWhere((a) => a.id == 'a').searchEnabled,
      );
      expect(tester.widget<ListTile>(duckduckgo).selected, true);
      await tester.tap(find.byKey(const Key('search_picker_switch')));
      await _settle(
        tester,
        () =>
            !assistants.assistants.firstWhere((a) => a.id == 'a').searchEnabled,
      );
      await tester.tap(find.byKey(const Key('search_picker_manage')));
      await tester.pumpAndSettle();
      expect(find.byType(SearchServicesPage), findsOneWidget);
      expect(
        assistants.assistants.firstWhere((a) => a.id == 'a').searchEnabled,
        false,
      );
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('设为当前服务'), findsNothing);
      expect(find.byType(PopupMenuItem<String>), findsOneWidget);
      expect(search.selectedId, 'duckduckgo');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'search switch and settings button fit a narrow large-text sheet',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final search = SearchProvider(
        repository: SearchRepository(db, preferences: KvStorage()),
      );
      await search.ensureLoaded();
      addTearDown(() async {
        search.dispose();
        await db.close();
      });
      await tester.pumpWidget(
        _app(
          search,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showSearchPicker(
                context,
                enabled: false,
                onChanged: (_) async {},
              ),
              child: const Text('Open'),
            ),
          ),
          scale: 2,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_picker_manage')), findsOneWidget);
      expect(find.byKey(const Key('search_picker_switch')), findsOneWidget);
      expect(find.byKey(const ValueKey('search_picker_bing')), findsNothing);
      expect(
        find.byKey(const ValueKey('search_picker_duckduckgo')),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('search_picker_switch')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('search_picker_switch')))
            .value,
        true,
      );
      expect(find.byKey(const ValueKey('search_picker_bing')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('search_picker_duckduckgo')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('search_picker_manage')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'service page adds an API configuration and saves credentials and name',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final search = SearchProvider(
        repository: SearchRepository(db, preferences: KvStorage()),
      );
      await search.ensureLoaded();
      addTearDown(() async {
        search.dispose();
        await db.close();
      });
      await tester.pumpWidget(_app(search, const SearchServicesPage()));
      await tester.pumpAndSettle();
      expect(find.text('配置联网搜索服务'), findsNothing);
      expect(find.textContaining('当前服务'), findsNothing);
      for (final service in search.services) {
        final tile = tester.widget<ListTile>(
          find.widgetWithText(ListTile, service.name),
        );
        expect(tile.subtitle, isNull);
        expect(
          (tile.leading! as SearchProviderIcon).provider,
          service.provider,
        );
      }
      await tester.tap(find.byKey(const Key('search_service_add')));
      await tester.pumpAndSettle();
      for (final type in WebSearchProvider.values) {
        final tile = tester.widget<ListTile>(
          find.widgetWithText(ListTile, type.displayName).last,
        );
        expect((tile.leading! as SearchProviderIcon).provider, type);
      }
      await tester.tap(find.text('Tavily'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('search_service_name')),
        'Work search',
      );
      await tester.enterText(
        find.byKey(const Key('search_service_api_key')),
        'test-key',
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('search_service_save')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('search_service_save')));
      await _settle(tester, () => search.services.length == 3);
      expect(search.services.last.name, 'Work search');
      expect(search.services.last.apiKey, 'test-key');
      expect(search.selectedId, 'bing');
      expect(find.text('Work search'), findsOneWidget);
      final tile = tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Work search'),
      );
      expect(tile.subtitle, isNull);
      expect(
        (tile.leading! as SearchProviderIcon).provider,
        WebSearchProvider.tavily,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
