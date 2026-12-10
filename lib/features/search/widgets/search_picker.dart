import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:servllama/features/search/pages/search_services_page.dart';
import 'package:servllama/features/search/providers/search_provider.dart';
import 'package:servllama/l10n/l10n.dart';
import 'package:servllama/shared/widgets/async_action.dart';

Future<void> showSearchPicker(
  BuildContext context, {
  required bool enabled,
  required bool supportsSearch,
  required Future<void> Function(bool) onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _SearchPicker(
    enabled: enabled,
    supportsSearch: supportsSearch,
    onChanged: onChanged,
  ),
);

class _SearchPicker extends StatefulWidget {
  const _SearchPicker({
    required this.enabled,
    required this.supportsSearch,
    required this.onChanged,
  });
  final bool enabled, supportsSearch;
  final Future<void> Function(bool) onChanged;
  @override
  State<_SearchPicker> createState() => _SearchPickerState();
}

class _SearchPickerState extends State<_SearchPicker> {
  bool busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<SearchProvider>().ensureLoaded());
    });
  }

  Future<void> _choose(String? id) async {
    if (busy) return;
    setState(() => busy = true);
    await runUiAction(context, () async {
      if (id != null) await context.read<SearchProvider>().select(id);
      await widget.onChanged(id != null);
      if (mounted) Navigator.pop(context);
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<SearchProvider>();
    final l = context.l10n;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(l.v2ToolSearch, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(l.searchPickerDescription),
            if (!widget.supportsSearch)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(l.searchModelUnsupported),
              ),
            ListTile(
              key: const Key('search_picker_off'),
              title: Text(l.searchOff),
              leading: Icon(
                !widget.enabled
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              onTap: busy ? null : () => _choose(null),
            ),
            if (!p.loaded && p.error == null) const LinearProgressIndicator(),
            if (p.error != null)
              TextButton(onPressed: p.load, child: Text(l.v2ToolRetryLoad)),
            if (p.loaded && p.services.isEmpty) Text(l.searchServicesEmpty),
            if (p.loaded && widget.enabled && p.selected == null)
              Text(l.searchSelectService),
            for (final service in p.services)
              ListTile(
                key: ValueKey('search_picker_${service.id}'),
                title: Text(service.name),
                leading: Icon(
                  widget.enabled && p.selectedId == service.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                onTap: busy || !widget.supportsSearch || !service.isConfigured
                    ? null
                    : () => _choose(service.id),
              ),
            const Divider(),
            ListTile(
              key: const Key('search_picker_manage'),
              title: Text(l.searchManageServices),
              leading: const Icon(Icons.settings_outlined),
              trailing: const Icon(Icons.chevron_right),
              onTap: busy
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SearchServicesPage(),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
