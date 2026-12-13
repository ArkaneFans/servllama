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
    this.region = 'us-en',
    this.engines = '',
    this.language = '',
    this.username = '',
    this.password = '',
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

  final String id, name, baseUrl, apiKey, depth, region;
  final String engines, language, username, password;
  final WebSearchProvider provider;

  int get maxQueryLength => provider == WebSearchProvider.deepseek ? 128 : 512;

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
    if ((provider == WebSearchProvider.tavily ||
            provider == WebSearchProvider.deepseek) &&
        apiKey.trim().isEmpty) {
      throw FormatException('${provider.displayName} API key is required');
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
    if (provider == WebSearchProvider.duckduckgo) 'region': region,
    if (provider == WebSearchProvider.searxng) ...{
      'engines': engines,
      'language': language,
      'username': username,
      'password': password,
    },
  };

  factory SearchServiceConfig.fromJson(Map<String, dynamic> json) =>
      SearchServiceConfig(
        id: json['id'] as String,
        name: json['name'] as String,
        provider: WebSearchProvider.values.byName(json['provider'] as String),
        baseUrl: json['baseUrl'] as String? ?? '',
        apiKey: json['apiKey'] as String? ?? '',
        depth: json['depth'] as String? ?? 'basic',
        region: json['region'] as String? ?? 'us-en',
        engines: json['engines'] as String? ?? '',
        language: json['language'] as String? ?? '',
        username: json['username'] as String? ?? '',
        password: json['password'] as String? ?? '',
      );
}

extension SearchProviderLabel on WebSearchProvider {
  String get displayName => switch (this) {
    WebSearchProvider.bing => 'Bing',
    WebSearchProvider.duckduckgo => 'DuckDuckGo',
    WebSearchProvider.tavily => 'Tavily',
    WebSearchProvider.searxng => 'SearXNG',
    WebSearchProvider.deepseek => 'DeepSeek',
  };

  String get documentationUrl => switch (this) {
    WebSearchProvider.bing => 'https://www.bing.com',
    WebSearchProvider.duckduckgo => 'https://duckduckgo.com',
    WebSearchProvider.tavily => 'https://app.tavily.com/home',
    WebSearchProvider.searxng => 'https://docs.searxng.org',
    WebSearchProvider.deepseek => 'https://platform.deepseek.com/api_keys',
  };
}

/// Execution input stays in memory; credentials never enter Run snapshots.
class SearchExecutionConfig {
  const SearchExecutionConfig(this.service, {this.maxResults = 5});
  final SearchServiceConfig service;
  final int maxResults;
}
