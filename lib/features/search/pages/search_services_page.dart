import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/search/models/search_service_config.dart';
import 'package:servllama/features/search/pages/search_service_editor.dart';
import 'package:servllama/features/search/providers/search_provider.dart';
import 'package:servllama/l10n/l10n.dart';
import 'package:servllama/shared/widgets/app_scaffold.dart';
import 'package:servllama/shared/widgets/async_action.dart';
import 'package:servllama/shared/widgets/settings_section.dart';

class SearchServicesPage extends StatefulWidget {
  const SearchServicesPage({super.key});
  @override
  State<SearchServicesPage> createState() => _SearchServicesPageState();
}

class _SearchServicesPageState extends State<SearchServicesPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<SearchProvider>().ensureLoaded());
    });
  }

  Future<void> _edit(SearchServiceConfig service) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SearchServiceEditor(service: service),
    ),
  );

  Future<void> _add() async {
    final type = await showModalBottomSheet<WebSearchProvider>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                context.l10n.searchAddService,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            for (final type in WebSearchProvider.values)
              ListTile(
                title: Text(type.displayName),
                leading: const Icon(Icons.travel_explore),
                onTap: () => Navigator.pop(context, type),
              ),
          ],
        ),
      ),
    );
    if (type != null && mounted) await _edit(SearchServiceConfig.create(type));
  }

  Future<void> _delete(SearchServiceConfig service) async {
    final l = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.commonDelete),
        content: Text(l.searchDeleteConfirm(service.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.commonDelete),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await runUiAction(
        context,
        () => context.read<SearchProvider>().delete(service.id),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<SearchProvider>();
    final l = context.l10n;
    return AppScaffold(
      appBar: AppBar(
        title: Text(l.searchServices),
        actions: [
          IconButton(
            key: const Key('search_service_add'),
            tooltip: l.searchAddService,
            onPressed: p.loaded && p.error == null ? _add : null,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: !p.loaded || p.error != null
          ? Center(
              child: p.error == null
                  ? const CircularProgressIndicator()
                  : TextButton(
                      onPressed: p.load,
                      child: Text(l.v2ToolRetryLoad),
                    ),
            )
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              header: p.services.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text(l.searchServicesEmpty),
                    )
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(l.searchServicesDescription),
                    ),
              itemCount: p.services.length,
              onReorder: (from, to) {
                if (to > from) to--;
                final ids = p.services.map((s) => s.id).toList();
                ids.insert(to, ids.removeAt(from));
                unawaited(runUiAction(context, () => p.reorder(ids)));
              },
              itemBuilder: (context, index) {
                final service = p.services[index];
                return Padding(
                  key: ValueKey(service.id),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    child: ListTile(
                      leading: const Icon(Icons.travel_explore),
                      title: Text(service.name),
                      subtitle: Text(
                        service.id == p.selectedId
                            ? '${service.provider.displayName} · ${l.searchCurrentService}'
                            : service.provider.displayName,
                      ),
                      onTap: () => _edit(service),
                      trailing: PopupMenuButton<String>(
                        onSelected: (action) {
                          if (action == 'delete') {
                            unawaited(_delete(service));
                          } else {
                            unawaited(
                              runUiAction(context, () => p.select(service.id)),
                            );
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'select',
                            child: Text(l.searchUseService),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(l.commonDelete),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
              footer: SettingsSection.form(
                title: l.searchCommonOptions,
                children: [
                  DropdownButtonFormField<int>(
                    key: ValueKey('search_limit_${p.maxResults}'),
                    initialValue: p.maxResults,
                    decoration: InputDecoration(
                      labelText: l.v2SearchMaxResults,
                    ),
                    items: [
                      for (var i = 1; i <= 10; i++)
                        DropdownMenuItem(value: i, child: Text('$i')),
                    ],
                    onChanged: (value) =>
                        runUiAction(context, () => p.setMaxResults(value!)),
                  ),
                ],
              ),
            ),
    );
  }
}
