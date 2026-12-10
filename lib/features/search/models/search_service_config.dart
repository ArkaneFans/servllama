import 'package:servllama/core/utils/new_id.dart';
import 'package:servllama/features/agent/models/web_search.dart';

class SearchServiceConfig {
  const SearchServiceConfig({
    required this.id,
    required this.name,
    required this.provider,
    this.baseUrl = '',
    this.apiKey = '',
    this.depth = 'basic',
  });

  factory SearchServiceConfig.create(WebSearchProvider provider) =>
      SearchServiceConfig(
        id: newId(),
        name: provider.displayName,
        provider: provider,
        baseUrl: provider == WebSearchProvider.tavily
            ? 'https://api.tavily.com/search'
            : '',
      );

  final String id, name, baseUrl, apiKey, depth;
  final WebSearchProvider provider;

  bool get isConfigured {
    try {
      validate();
      return true;
    } on FormatException {
      return false;
    }
  }

  void validate() {
    if (id.isEmpty || name.trim().isEmpty || name.length > 120) {
      throw const FormatException('Invalid search service name');
    }
    if (provider == WebSearchProvider.tavily ||
        provider == WebSearchProvider.searxng) {
      final uri = Uri.tryParse(baseUrl);
      if (uri == null ||
          !const {'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment) {
        throw const FormatException('Invalid search service URL');
      }
    }
    if (provider == WebSearchProvider.tavily && apiKey.trim().isEmpty) {
      throw const FormatException('Tavily API key is required');
    }
    if (!const {'basic', 'advanced'}.contains(depth)) {
      throw const FormatException('Invalid search depth');
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'provider': provider.name,
    if (baseUrl.isNotEmpty) 'baseUrl': baseUrl,
    if (apiKey.isNotEmpty) 'apiKey': apiKey,
    if (provider == WebSearchProvider.tavily) 'depth': depth,
  };

  factory SearchServiceConfig.fromJson(Map<String, dynamic> json) =>
      SearchServiceConfig(
        id: json['id'] as String,
        name: json['name'] as String,
        provider: WebSearchProvider.values.byName(json['provider'] as String),
        baseUrl: json['baseUrl'] as String? ?? '',
        apiKey: json['apiKey'] as String? ?? '',
        depth: json['depth'] as String? ?? 'basic',
      );
}

extension SearchProviderLabel on WebSearchProvider {
  String get displayName => switch (this) {
    WebSearchProvider.bing => 'Bing',
    WebSearchProvider.duckduckgo => 'DuckDuckGo',
    WebSearchProvider.tavily => 'Tavily',
    WebSearchProvider.searxng => 'SearXNG',
  };

  String get documentationUrl => switch (this) {
    WebSearchProvider.bing => 'https://www.bing.com',
    WebSearchProvider.duckduckgo => 'https://duckduckgo.com',
    WebSearchProvider.tavily => 'https://app.tavily.com/home',
    WebSearchProvider.searxng => 'https://docs.searxng.org',
  };
}

/// Execution input stays in memory; credentials never enter Run snapshots.
class SearchExecutionConfig {
  const SearchExecutionConfig(this.service, {this.maxResults = 5});
  final SearchServiceConfig service;
  final int maxResults;
}
