import 'dart:convert';

import 'package:servllama/core/database/app_database.dart';
import 'package:servllama/core/security/log_redactor.dart';
import 'package:servllama/core/storage/kv_storage.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/search/models/search_service_config.dart';

class SearchRepository {
  SearchRepository(this.db, {KvStorage? preferences})
    : preferences = preferences ?? KvStorage.instance;
  final AppDatabase db;
  final KvStorage preferences;
  static const initializedKey = 'search.initialized';
  static const selectedKey = 'search.selectedServiceId';
  static const maxResultsKey = 'search.maxResults';

  /// Runs after legacy import and before assistant restoration. The SQL marker
  /// and converted records commit together; a deleted catalog stays deleted.
  Future<void> initialize() async {
    if (await db.metadata(initializedKey) != null) return;
    final activeId = await preferences.getString('v2.activeAssistant');
    await db.transaction(() async {
      if (await db.metadata(initializedKey) != null) return;
      final rows = await db.query(
        'SELECT id,config FROM assistants ORDER BY name',
      );
      Map<String, dynamic>? active;
      for (final row in rows) {
        final json = Map<String, dynamic>.from(
          jsonDecode(row.read<String>('config')) as Map,
        );
        if (active == null || row.read<String>('id') == activeId) {
          active = json;
        }
      }
      final oldOptions = active?['webSearch'] as Map?;
      final oldProvider = oldOptions?['provider'] as String? ?? 'bing';
      final oldLimit = oldOptions?['maxResults'] as int? ?? 5;
      for (final type in [
        WebSearchProvider.bing,
        WebSearchProvider.duckduckgo,
      ]) {
        await _write(
          SearchServiceConfig(
            id: type.name,
            name: type.displayName,
            provider: type,
          ),
        );
      }
      await preferences.setString(
        selectedKey,
        oldProvider == 'duckduckgo' ? 'duckduckgo' : 'bing',
      );
      await preferences.setInt(maxResultsKey, oldLimit.clamp(1, 10));
      for (final row in rows) {
        final json = Map<String, dynamic>.from(
          jsonDecode(row.read<String>('config')) as Map,
        );
        final tools = List<String>.from(json['tools'] as List? ?? []);
        json['searchEnabled'] ??= tools.contains('web_search');
        json['tools'] = tools.where((name) => name != 'web_search').toList();
        json.remove('webSearch');
        await db.execute('UPDATE assistants SET config=? WHERE id=?', [
          jsonEncode(json),
          row.read<String>('id'),
        ]);
      }
      await db.setMetadata(initializedKey, '1');
    });
  }

  Future<List<SearchServiceConfig>> services() async {
    final values =
        (await db.query(
              'SELECT config FROM search_services ORDER BY sort_order,id',
            ))
            .map(
              (row) => SearchServiceConfig.fromJson(
                Map<String, dynamic>.from(
                  jsonDecode(row.read<String>('config')) as Map,
                ),
              ),
            )
            .toList();
    for (final value in values) {
      LogRedactor.remember(value.apiKey);
      LogRedactor.remember(value.password);
    }
    return values;
  }

  Future<int> maxResults() async =>
      await preferences.getInt(maxResultsKey) ?? 5;
  Future<String?> selectedId() => preferences.getString(selectedKey);

  Future<SearchExecutionConfig?> execution() async {
    await initialize();
    final id = await selectedId();
    final limit = await maxResults();
    final selected = (await services()).where((s) => s.id == id).firstOrNull;
    return selected == null
        ? null
        : SearchExecutionConfig(selected, maxResults: limit);
  }

  Future<void> _write(SearchServiceConfig service) async {
    final order = (await db.query(
      'SELECT COALESCE(MAX(sort_order),-1)+1 AS next FROM search_services',
    )).single.read<int>('next');
    await db.execute(
      'INSERT INTO search_services(id,name,sort_order,config) VALUES(?,?,?,?) '
      'ON CONFLICT(id) DO UPDATE SET name=excluded.name,config=excluded.config',
      [service.id, service.name, order, jsonEncode(service.toJson())],
    );
  }

  Future<void> save(SearchServiceConfig service) async {
    service.validate();
    LogRedactor.remember(service.apiKey);
    LogRedactor.remember(service.password);
    await db.transaction(() => _write(service));
  }

  Future<void> select(String id) async {
    final service = (await services()).where((s) => s.id == id).firstOrNull;
    if (service == null) throw StateError('Search service missing');
    service.validate();
    await preferences.setString(selectedKey, id);
  }

  Future<void> setMaxResults(int value) async {
    if (value < 1 || value > 10) {
      throw const FormatException('Invalid result limit');
    }
    await preferences.setInt(maxResultsKey, value);
  }

  Future<void> delete(String id) async {
    await db.execute('DELETE FROM search_services WHERE id=?', [id]);
    if (await selectedId() == id) {
      await preferences.remove(selectedKey);
    }
  }

  Future<void> reorder(List<String> ids) => db.transaction(() async {
    for (var i = 0; i < ids.length; i++) {
      await db.execute('UPDATE search_services SET sort_order=? WHERE id=?', [
        i,
        ids[i],
      ]);
    }
  });
}
