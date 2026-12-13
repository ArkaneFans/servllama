import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:servllama/features/search/pages/search_services_page.dart';
import 'package:servllama/features/search/providers/search_provider.dart';
import 'package:servllama/features/search/widgets/search_provider_icon.dart';
import 'package:servllama/l10n/l10n.dart';
import 'package:servllama/shared/widgets/async_action.dart';

Future<void> showSearchPicker(
  BuildContext context, {
  required bool enabled,
  required Future<void> Function(bool) onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _SearchPicker(enabled: enabled, onChanged: onChanged),
);

class _SearchPicker extends StatefulWidget {
  const _SearchPicker({required this.enabled, required this.onChanged});
  final bool enabled;
  final Future<void> Function(bool) onChanged;
  @override
  State<_SearchPicker> createState() => _SearchPickerState();
}

class _SearchPickerState extends State<_SearchPicker> {
  bool busy = false;
  late bool enabled;
  @override
  void initState() {
    super.initState();
    enabled = widget.enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<SearchProvider>().ensureLoaded());
    });
  }

  Future<void> _setEnabled(bool value) async {
    if (busy) return;
    setState(() => busy = true);
    await runUiAction(context, () async {
      await widget.onChanged(value);
      if (mounted) setState(() => enabled = value);
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> _choose(String id) async {
    if (busy) return;
    setState(() => busy = true);
    await runUiAction(context, () async {
      await context.read<SearchProvider>().select(id);
      await widget.onChanged(true);
      if (mounted) Navigator.pop(context);
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<SearchProvider>();
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Material(
              color: colors.surfaceContainerLow,
              shape: shape,
              child: ListTile(
                key: const Key('search_picker_toggle'),
                shape: shape,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                minLeadingWidth: 24,
                horizontalTitleGap: 12,
                title: Text(l.v2ToolSearch),
                leading: Icon(
                  Icons.travel_explore,
                  color: enabled ? colors.primary : colors.onSurfaceVariant,
                ),
                onTap: busy ? null : () => _setEnabled(!enabled),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('search_picker_manage'),
                      tooltip: l.searchManageServices,
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: busy
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const SearchServicesPage(),
                              ),
                            ),
                    ),
                    Semantics(
                      label: l.v2ToolSearch,
                      child: Switch(
                        key: const Key('search_picker_switch'),
                        value: enabled,
                        onChanged: busy ? null : _setEnabled,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (enabled) ...[
              const SizedBox(height: 12),
              if (!p.loaded && p.error == null) const LinearProgressIndicator(),
              if (p.error != null)
                TextButton(onPressed: p.load, child: Text(l.v2ToolRetryLoad)),
              if (p.loaded && p.services.isEmpty) Text(l.searchServicesEmpty),
              if (p.loaded && p.selected == null) Text(l.searchSelectService),
              for (final service in p.services)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: p.selectedId == service.id
                        ? colors.primaryContainer
                        : Colors.transparent,
                    shape: shape,
                    child: ListTile(
                      key: ValueKey('search_picker_${service.id}'),
                      shape: shape,
                      leading: SearchProviderIcon(provider: service.provider),
                      title: Text(service.name),
                      selected: p.selectedId == service.id,
                      selectedColor: colors.onPrimaryContainer,
                      onTap: busy || !service.isConfigured
                          ? null
                          : () => _choose(service.id),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
