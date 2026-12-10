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

Widget _app(SearchProvider search, Widget child) =>
    ChangeNotifierProvider.value(
      value: search,
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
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
                supportsSearch: true,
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
      await tester.tap(find.byKey(const ValueKey('search_picker_duckduckgo')));
      await _settle(
        tester,
        () =>
            assistants.assistants.firstWhere((a) => a.id == 'a').searchEnabled,
      );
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
      await tester.tap(find.byKey(const Key('search_picker_off')));
      await _settle(
        tester,
        () =>
            !assistants.assistants.firstWhere((a) => a.id == 'a').searchEnabled,
      );
      expect(search.selectedId, 'duckduckgo');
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
      await tester.tap(find.byKey(const Key('search_service_add')));
      await tester.pumpAndSettle();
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
      expect(tester.takeException(), isNull);
    },
  );
}
