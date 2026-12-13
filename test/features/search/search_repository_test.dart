import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:servllama/core/database/app_database.dart';
import 'package:servllama/core/storage/kv_storage.dart';
import 'package:servllama/core/security/log_redactor.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/search/models/search_service_config.dart';
import 'package:servllama/features/search/repositories/search_repository.dart';

class _PublishedDatabase extends AppDatabase {
  _PublishedDatabase(super.executor);
  @override
  int get schemaVersion => 3;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await m.deleteTable('search_services');
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('v3 upgrade preserves history and migrates each assistant once', () async {
    SharedPreferences.setMockInitialValues({'v2.activeAssistant': 'b'});
    final dir = await Directory.systemTemp.createTemp('search-migration');
    final file = File('${dir.path}/database.sqlite');
    final old = _PublishedDatabase(NativeDatabase(file));
    for (final id in ['a', 'b']) {
      await old.execute('INSERT INTO assistants VALUES(?,?,?,?)', [
        id,
        id,
        2,
        jsonEncode({
          'id': id,
          'name': id,
          'revision': 2,
          'tools': id == 'b' ? ['clock', 'web_search'] : ['clock'],
          'webSearch': {
            'provider': id == 'b' ? 'duckduckgo' : 'bing',
            'maxResults': 8,
          },
        }),
      ]);
    }
    await old.execute(
      "INSERT INTO conversations VALUES('c','Old chat','b',0,0)",
    );
    const snapshot =
        '{"assistant":{"tools":["web_search"],"webSearch":{"provider":"bing"}}}';
    await old.execute('INSERT INTO generation_runs VALUES(?,?,?,?,?,?)', [
      'r',
      'c',
      'completed',
      snapshot,
      '{}',
      0,
    ]);
    await old.close();
    final db = AppDatabase(NativeDatabase(file));
    final r = SearchRepository(db, preferences: KvStorage());
    try {
      await r.initialize();
      expect(
        (await db.query(
          'PRAGMA user_version',
        )).single.read<int>('user_version'),
        4,
      );
      final assistants = (await db.query(
        'SELECT config FROM assistants ORDER BY id',
      )).map((row) => jsonDecode(row.read<String>('config')) as Map).toList();
      expect(assistants[0]['searchEnabled'], false);
      expect(assistants[1]['searchEnabled'], true);
      expect(assistants[1]['tools'], ['clock']);
      expect(assistants.every((a) => !a.containsKey('webSearch')), true);
      expect(await r.selectedId(), 'duckduckgo');
      expect(await r.maxResults(), 8);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SearchRepository.selectedKey), 'duckduckgo');
      expect(prefs.getInt(SearchRepository.maxResultsKey), 8);
      expect(await db.metadata(SearchRepository.selectedKey), isNull);
      expect(await db.metadata(SearchRepository.maxResultsKey), isNull);
      expect(
        (await db.query(
          'SELECT snapshot FROM generation_runs',
        )).single.read<String>('snapshot'),
        snapshot,
      );
      expect(
        (await db.query(
          'SELECT title FROM conversations',
        )).single.read<String>('title'),
        'Old chat',
      );
      await r.delete('bing');
      await r.delete('duckduckgo');
      await r.initialize();
      expect(await r.services(), isEmpty);
      expect(await r.selectedId(), isNull);
      expect(prefs.containsKey(SearchRepository.selectedKey), false);
      expect(await db.query('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });

  test(
    'service identity survives reorder; selected deletion does not erase another config',
    () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final r = SearchRepository(db, preferences: KvStorage());
      try {
        await r.initialize();
        const service = SearchServiceConfig(
          id: 'tavily',
          name: 'Work',
          provider: WebSearchProvider.tavily,
          baseUrl: 'https://api.tavily.com/search',
          apiKey: 'test-key',
        );
        await r.save(service);
        await r.select(service.id);
        await r.reorder(['tavily', 'duckduckgo', 'bing']);
        expect((await r.services()).first.apiKey, 'test-key');
        expect(await r.selectedId(), service.id);
        final execution = await r.execution();
        await r.setMaxResults(2);
        expect(execution!.maxResults, 5);
        expect((await r.execution())!.maxResults, 2);
        final restored = SearchRepository(db, preferences: KvStorage());
        expect(await restored.selectedId(), service.id);
        expect(await restored.maxResults(), 2);
        await r.delete(service.id);
        expect(await r.selectedId(), isNull);
        expect((await r.services()).map((s) => s.id), ['duckduckgo', 'bing']);
      } finally {
        await db.close();
      }
    },
  );

  test(
    'missing preferences use defaults without reading former SQL values',
    () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final r = SearchRepository(db, preferences: KvStorage());
      try {
        await r.initialize();
        await r.preferences.remove(SearchRepository.selectedKey);
        await r.preferences.remove(SearchRepository.maxResultsKey);
        await db.setMetadata(SearchRepository.selectedKey, 'duckduckgo');
        await db.setMetadata(SearchRepository.maxResultsKey, '9');
        await r.initialize();
        expect(await r.selectedId(), isNull);
        expect(await r.maxResults(), 5);
        expect(await r.execution(), isNull);
      } finally {
        await db.close();
      }
    },
  );

  test(
    'DuckDuckGo regions and DeepSeek credentials survive repository reload',
    () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final repository = SearchRepository(db, preferences: KvStorage());
      try {
        await repository.initialize();
        final oldDuckDuckGo = SearchServiceConfig.fromJson({
          'id': 'duckduckgo',
          'name': 'DuckDuckGo',
          'provider': 'duckduckgo',
        });
        expect(oldDuckDuckGo.region, 'us-en');
        await repository.save(
          const SearchServiceConfig(
            id: 'duckduckgo',
            name: 'Regional search',
            provider: WebSearchProvider.duckduckgo,
            region: 'cn-zh',
          ),
        );
        await repository.save(
          const SearchServiceConfig(
            id: 'deepseek',
            name: 'DeepSeek',
            provider: WebSearchProvider.deepseek,
            apiKey: 'test-key',
          ),
        );
        await repository.select('deepseek');
        final restored = SearchRepository(db, preferences: KvStorage());
        final configs = await restored.services();
        expect(
          configs.firstWhere((item) => item.id == 'duckduckgo').region,
          'cn-zh',
        );
        final deepseek = configs.firstWhere((item) => item.id == 'deepseek');
        expect(deepseek.apiKey, 'test-key');
        expect(deepseek.isConfigured, isTrue);
        expect(deepseek.toJson(), isNot(contains('region')));
        expect(
          (await restored.execution())!.service.provider,
          WebSearchProvider.deepseek,
        );
        expect(
          SearchServiceConfig.create(WebSearchProvider.deepseek).isConfigured,
          isFalse,
        );
      } finally {
        await db.close();
      }
    },
  );

  test(
    'SearXNG optional configuration survives reload without changing older records',
    () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.memory();
      final repository = SearchRepository(db, preferences: KvStorage());
      try {
        await repository.initialize();
        final previous = SearchServiceConfig.fromJson({
          'id': 'self',
          'name': 'SearXNG',
          'provider': 'searxng',
          'baseUrl': 'https://search.example',
        });
        expect(previous.isConfigured, isTrue);
        expect(
          [
            previous.engines,
            previous.language,
            previous.username,
            previous.password,
          ],
          ['', '', '', ''],
        );
        const service = SearchServiceConfig(
          id: 'self',
          name: 'SearXNG',
          provider: WebSearchProvider.searxng,
          baseUrl: 'https://search.example',
          engines: 'google,duckduckgo',
          language: 'zh-CN',
          username: 'demo',
          password: ' secret密码 ',
        );
        await repository.save(service);
        await repository.select(service.id);
        final restored = SearchRepository(db, preferences: KvStorage());
        expect(
          (await restored.execution())!.service.toJson(),
          service.toJson(),
        );
        expect(LogRedactor.redact(' secret密码 '), '[REDACTED]');
        expect(
          SearchServiceConfig.create(WebSearchProvider.bing).toJson(),
          isNot(contains('password')),
        );
      } finally {
        await db.close();
      }
    },
  );
}
