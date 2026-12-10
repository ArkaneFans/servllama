import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/agent/services/web_search_service.dart';
import 'package:servllama/features/agent/widgets/web_search_receipt.dart';
import 'package:servllama/features/search/models/search_service_config.dart';
import 'package:servllama/features/search/providers/search_provider.dart';
import 'package:servllama/l10n/l10n.dart';
import 'package:servllama/shared/widgets/app_scaffold.dart';
import 'package:servllama/shared/widgets/form_list_view.dart';
import 'package:servllama/shared/widgets/settings_section.dart';
import 'package:servllama/shared/widgets/async_action.dart';
import 'dart:convert';

class SearchServiceEditor extends StatefulWidget {
  const SearchServiceEditor({
    super.key,
    required this.service,
    this.searchService,
  });
  final SearchServiceConfig service;
  final WebSearchService? searchService;
  @override
  State<SearchServiceEditor> createState() => _SearchServiceEditorState();
}

class _SearchServiceEditorState extends State<SearchServiceEditor> {
  late final name = TextEditingController(text: widget.service.name);
  late final url = TextEditingController(text: widget.service.baseUrl);
  late final apiKey = TextEditingController(text: widget.service.apiKey);
  final query = TextEditingController();
  late final search = widget.searchService ?? WebSearchService();
  late String depth = widget.service.depth;
  CancelToken? request;
  bool busy = false, hiddenKey = true;
  Map<String, dynamic>? receipt;
  String? testError;

  SearchServiceConfig get draft => SearchServiceConfig(
    id: widget.service.id,
    name: name.text.trim(),
    provider: widget.service.provider,
    baseUrl: url.text.trim(),
    apiKey: apiKey.text.trim(),
    depth: depth,
  );

  @override
  void dispose() {
    request?.cancel('search editor closed');
    if (widget.searchService == null) search.dispose();
    for (final controller in [name, url, apiKey, query]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (busy) return;
    setState(() => busy = true);
    await runUiAction(context, () async {
      await context.read<SearchProvider>().save(draft);
      if (mounted) Navigator.pop(context);
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> _test() async {
    if (busy || query.text.trim().isEmpty) return;
    final options = draft;
    final token = request = CancelToken();
    final limit = context.read<SearchProvider>().maxResults;
    setState(() {
      busy = true;
      receipt = null;
      testError = null;
    });
    try {
      final result = await search.search(
        query.text,
        service: options,
        maxResults: limit,
        cancelToken: token,
      );
      if (mounted) {
        setState(() => receipt = {'result': jsonEncode(result.toJson())});
      }
    } on WebSearchException catch (error) {
      if (mounted) {
        setState(() => receipt = {'searchFailure': error.reason.name});
      }
    } catch (_) {
      if (mounted && !token.isCancelled) {
        setState(() => testError = context.l10n.searchConfigurationInvalid);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final type = widget.service.provider;
    return AppScaffold(
      appBar: AppBar(title: Text(type.displayName)),
      body: FormListView(
        children: [
          SettingsSection.form(
            title: l.searchServiceConfiguration,
            children: [
              TextField(
                key: const Key('search_service_name'),
                controller: name,
                enabled: !busy,
                decoration: InputDecoration(labelText: l.v2Name),
              ),
              if (type == WebSearchProvider.tavily ||
                  type == WebSearchProvider.searxng)
                TextField(
                  key: const Key('search_service_url'),
                  controller: url,
                  enabled: !busy,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: l.searchServiceUrl,
                    helperText: type == WebSearchProvider.searxng
                        ? l.searchSearxngHint
                        : null,
                  ),
                ),
              if (type == WebSearchProvider.tavily) ...[
                TextField(
                  key: const Key('search_service_api_key'),
                  controller: apiKey,
                  enabled: !busy,
                  obscureText: hiddenKey,
                  decoration: InputDecoration(
                    labelText: l.v2ApiKey,
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => hiddenKey = !hiddenKey),
                      icon: Icon(
                        hiddenKey ? Icons.visibility : Icons.visibility_off,
                      ),
                    ),
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: depth,
                  decoration: InputDecoration(labelText: l.searchDepth),
                  items: [
                    DropdownMenuItem(
                      value: 'basic',
                      child: Text(l.searchDepthBasic),
                    ),
                    DropdownMenuItem(
                      value: 'advanced',
                      child: Text(l.searchDepthAdvanced),
                    ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(() => depth = value!),
                ),
              ],
              if (type == WebSearchProvider.bing ||
                  type == WebSearchProvider.duckduckgo)
                Text(l.searchNoCredentials),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => runUiAction(context, () async {
                    await launchUrl(
                      Uri.parse(type.documentationUrl),
                      mode: LaunchMode.externalApplication,
                    );
                  }),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text(l.searchProviderDocumentation),
                ),
              ),
            ],
          ),
          SettingsSection.form(
            title: l.searchTest,
            children: [
              TextField(
                key: const Key('search_test_query'),
                controller: query,
                enabled: !busy,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _test(),
                decoration: InputDecoration(hintText: l.searchQueryHint),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const Key('search_test_run'),
                  onPressed: busy || query.text.trim().isEmpty ? null : _test,
                  icon: busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.search),
                  label: Text(l.searchTest),
                ),
              ),
              if (testError != null) Text(testError!),
              if (receipt != null) WebSearchReceipt(payload: receipt!),
            ],
          ),
          FilledButton(
            key: const Key('search_service_save'),
            onPressed: busy ? null : _save,
            child: Text(l.commonSave),
          ),
        ],
      ),
    );
  }
}
