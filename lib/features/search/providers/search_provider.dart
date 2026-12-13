import 'package:flutter/foundation.dart';
import 'package:servllama/core/database/app_database.dart';
import 'package:servllama/features/search/models/search_service_config.dart';
import 'package:servllama/features/search/repositories/search_repository.dart';

class SearchProvider extends ChangeNotifier {
  SearchProvider({SearchRepository? repository}) : _repository = repository;
  SearchRepository? _repository;
  Future<SearchRepository> get repository async =>
      _repository ??= SearchRepository(await AppDatabase.shared());
  List<SearchServiceConfig> services = const [];
  String? selectedId;
  int maxResults = 5;
  bool loaded = false;
  Object? error;
  bool _disposed = false;
  Future<void>? _load;
  Future<void> _writes = Future.value();
  SearchServiceConfig? get selected =>
      services.where((s) => s.id == selectedId).firstOrNull;

  Future<void> ensureLoaded() => _load ?? (loaded ? Future.value() : load());
  Future<void> load() => _load ??= _restore().whenComplete(() => _load = null);
  Future<void> _restore() async {
    try {
      final r = await repository;
      await r.initialize();
      await _refresh(r);
      error = null;
      loaded = true;
    } catch (e) {
      error = e;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _refresh(SearchRepository r) async {
    final values = await r.services();
    final id = await r.selectedId();
    final limit = await r.maxResults();
    if (_disposed) return;
    services = List.unmodifiable(values);
    selectedId = id;
    maxResults = limit;
  }

  Future<void> _change(Future<void> Function(SearchRepository) action) async {
    await ensureLoaded();
    if (!loaded || error != null) {
      throw StateError('Search settings unavailable');
    }
    final work = _writes.then((_) async {
      final r = await repository;
      await action(r);
      await _refresh(r);
      if (!_disposed) notifyListeners();
    });
    _writes = work.then((_) {}, onError: (Object _, StackTrace __) {});
    await work;
  }

  Future<void> save(SearchServiceConfig service) =>
      _change((r) => r.save(service));
  Future<void> select(String id) => _change((r) => r.select(id));
  Future<void> delete(String id) => _change((r) => r.delete(id));
  Future<void> setMaxResults(int value) =>
      _change((r) => r.setMaxResults(value));
  Future<void> reorder(List<String> ids) => _change((r) => r.reorder(ids));

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
