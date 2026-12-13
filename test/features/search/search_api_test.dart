import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/agent/services/web_search_service.dart';
import 'package:servllama/features/search/models/search_service_config.dart';
import '../agent/web_search_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Tavily sends configured depth, credentials and limit; results contain only search data',
    () async {
      late RequestOptions captured;
      final dio = searchTestDio((options, _) {
        captured = options;
        return ResponseBody.fromString(
          jsonEncode({
            'results': [
              {
                'title': 'First',
                'url': 'https://docs.example/one',
                'content': 'Excerpt',
              },
              {
                'title': 'Duplicate',
                'url': 'https://docs.example/one',
                'content': '',
              },
              {'title': 'Unsafe', 'url': 'javascript:alert(1)', 'content': ''},
              {
                'title': 'Second',
                'url': 'https://docs.example/two',
                'content': 'Other',
              },
            ],
          }),
          200,
        );
      });
      final logger = AppLogger();
      try {
        final result = await WebSearchService(dio: dio, logger: logger).search(
          'private query',
          service: const SearchServiceConfig(
            id: 'api',
            name: 'API',
            provider: WebSearchProvider.tavily,
            apiKey: 'test-secret',
            baseUrl: 'https://api.example/search',
            depth: 'advanced',
          ),
          maxResults: 2,
          limit: 10,
          cancelToken: CancelToken(),
        );
        expect(captured.method, 'POST');
        expect(captured.headers['Authorization'], 'Bearer test-secret');
        final body = captured.data is String
            ? jsonDecode(captured.data as String)
            : captured.data;
        expect(body['max_results'], 2);
        expect(body['search_depth'], 'advanced');
        expect(result.items.map((i) => i.title), ['First', 'Second']);
        expect(
          result.toJson().keys,
          containsAll(['query', 'retrievedAt', 'items']),
        );
        expect(result.toJson(), isNot(contains('provider')));
        expect(
          logger.entriesFor(LogChannel.agent).map((e) => e.message).join(),
          allOf(
            isNot(contains('test-secret')),
            isNot(contains('private query')),
          ),
        );
      } finally {
        dio.close();
        logger.dispose();
      }
    },
  );

  test(
    'SearXNG uses the instance path and JSON output; malformed responses are distinct from no results',
    () async {
      final requests = <Uri>[];
      var malformed = false;
      final dio = searchTestDio((options, _) {
        requests.add(options.uri);
        return ResponseBody.fromString(
          malformed ? '<html>blocked</html>' : '{"results":[]}',
          200,
        );
      });
      final logger = AppLogger();
      final search = WebSearchService(dio: dio, logger: logger);
      const service = SearchServiceConfig(
        id: 'self',
        name: 'Self hosted',
        provider: WebSearchProvider.searxng,
        baseUrl: 'https://search.example/instance/',
      );
      try {
        expect(
          (await search.search(
            '中文 query',
            service: service,
            cancelToken: CancelToken(),
          )).items,
          isEmpty,
        );
        expect(requests.single.path, '/instance/search');
        expect(requests.single.queryParameters, {
          'q': '中文 query',
          'format': 'json',
        });
        malformed = true;
        await expectLater(
          search.search('test', service: service, cancelToken: CancelToken()),
          throwsA(
            isA<WebSearchException>().having(
              (e) => e.reason,
              'reason',
              WebSearchFailure.invalidResponse,
            ),
          ),
        );
      } finally {
        dio.close();
        logger.dispose();
      }
    },
  );

  test(
    'SearXNG sends optional engines, language and UTF-8 Basic authentication',
    () async {
      late RequestOptions captured;
      final dio = searchTestDio((request, _) {
        captured = request;
        return ResponseBody.fromString('{"results":[]}', 200);
      });
      final logger = AppLogger();
      try {
        final result = await WebSearchService(dio: dio, logger: logger).search(
          '中文 query',
          service: const SearchServiceConfig(
            id: 'self',
            name: 'Self hosted',
            provider: WebSearchProvider.searxng,
            baseUrl: 'https://search.example/instance/',
            engines: ' google,duckduckgo ',
            language: ' zh-CN ',
            username: 'demo',
            password: ' secret密码 ',
          ),
          cancelToken: CancelToken(),
        );
        expect(captured.method, 'GET');
        expect(captured.uri.path, '/instance/search');
        expect(captured.uri.queryParameters, {
          'q': '中文 query',
          'format': 'json',
          'engines': 'google,duckduckgo',
          'language': 'zh-CN',
        });
        final auth = captured.headers['Authorization'] as String;
        expect(auth, startsWith('Basic '));
        expect(utf8.decode(base64Decode(auth.substring(6))), 'demo: secret密码 ');
        expect(result.items, isEmpty);
        expect(jsonEncode(result.toJson()), isNot(contains('secret密码')));
        expect(
          logger
              .entriesFor(LogChannel.agent)
              .map((entry) => entry.message)
              .join(),
          allOf(isNot(contains(auth)), isNot(contains('secret密码'))),
        );
      } finally {
        dio.close();
        logger.dispose();
      }
    },
  );

  test(
    'SearXNG leaves empty options and incomplete authentication out of requests',
    () async {
      final requests = <RequestOptions>[];
      final dio = searchTestDio((request, _) {
        requests.add(request);
        return ResponseBody.fromString('{"results":[]}', 200);
      });
      final logger = AppLogger();
      try {
        for (final credentials in [('', ''), ('demo', ''), ('', 'secret')]) {
          await WebSearchService(dio: dio, logger: logger).search(
            'query',
            service: SearchServiceConfig(
              id: 'self',
              name: 'Self hosted',
              provider: WebSearchProvider.searxng,
              baseUrl: 'https://search.example',
              engines: ' ',
              language: ' ',
              username: credentials.$1,
              password: credentials.$2,
            ),
            cancelToken: CancelToken(),
          );
        }
        for (final request in requests) {
          expect(request.uri.queryParameters, {'q': 'query', 'format': 'json'});
          expect(request.headers, isNot(contains('Authorization')));
        }
      } finally {
        dio.close();
        logger.dispose();
      }
    },
  );

  test(
    'DeepSeek sends a bounded search request and prefers summaries',
    () async {
      late RequestOptions captured;
      final dio = searchTestDio((options, _) {
        captured = options;
        return ResponseBody.fromString(
          jsonEncode({
            'results': [
              {
                'title': 'Summary result',
                'url': 'https://docs.example/one#part',
                'summary': 'Detailed summary',
                'snippet': 'Short display snippet',
                'content': 'Full page content',
              },
              {'title': 'Duplicate', 'url': 'https://docs.example/one'},
              {'title': 'Unsafe', 'url': 'javascript:alert(1)'},
              {
                'title': 'Snippet result',
                'url': 'https://docs.example/two',
                'summary': '   ',
                'snippet': 'Fallback excerpt',
              },
              {'title': 'Extra', 'url': 'https://docs.example/three'},
            ],
          }),
          200,
        );
      });
      final logger = AppLogger();
      try {
        final result = await WebSearchService(dio: dio, logger: logger).search(
          'private query',
          service: const SearchServiceConfig(
            id: 'deepseek',
            name: 'DeepSeek',
            provider: WebSearchProvider.deepseek,
            apiKey: 'deepseek-test-key',
          ),
          maxResults: 2,
          limit: 10,
          cancelToken: CancelToken(),
        );
        expect(
          captured.uri.toString(),
          'https://api.deepseek.com/v1/tools/search',
        );
        expect(captured.method, 'POST');
        expect(captured.headers['Authorization'], 'Bearer deepseek-test-key');
        final body = captured.data is String
            ? jsonDecode(captured.data as String)
            : captured.data;
        expect(body, {
          'query': 'private query',
          'count': 2,
          'need_content': false,
        });
        expect(result.items.map((item) => item.snippet), [
          'Detailed summary',
          'Fallback excerpt',
        ]);
        expect(result.items.first.url, 'https://docs.example/one');
        expect(result.toJson(), isNot(contains('provider')));
        expect(
          jsonEncode(result.toJson()),
          isNot(contains('Full page content')),
        );
        expect(
          logger
              .entriesFor(LogChannel.agent)
              .map((entry) => entry.message)
              .join(),
          allOf(
            isNot(contains('private query')),
            isNot(contains('deepseek-test-key')),
          ),
        );
      } finally {
        dio.close();
        logger.dispose();
      }
    },
  );

  test(
    'DeepSeek handles empty results, failures and the 128-character limit',
    () async {
      var status = 200;
      var response = '{"results":[]}';
      var requests = 0;
      final dio = searchTestDio((_, _) {
        requests++;
        return ResponseBody.fromString(response, status);
      });
      final logger = AppLogger();
      const service = SearchServiceConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        provider: WebSearchProvider.deepseek,
        apiKey: 'test-key',
      );
      final search = WebSearchService(dio: dio, logger: logger);
      try {
        expect(
          (await search.search(
            '字' * 128,
            service: service,
            cancelToken: CancelToken(),
          )).items,
          isEmpty,
        );
        await expectLater(
          search.search(
            '字' * 129,
            service: service,
            cancelToken: CancelToken(),
          ),
          throwsFormatException,
        );
        expect(requests, 1);
        for (final code in [401, 429, 500]) {
          status = code;
          response = '{"error":{"message":"private server detail"}}';
          await expectLater(
            search.search(
              'query',
              service: service,
              cancelToken: CancelToken(),
            ),
            throwsA(
              isA<WebSearchException>().having(
                (error) => error.reason,
                'reason',
                code == 429
                    ? WebSearchFailure.rateLimited
                    : WebSearchFailure.unavailable,
              ),
            ),
          );
        }
        status = 200;
        response = '<html>Unexpected response</html>';
        await expectLater(
          search.search('query', service: service, cancelToken: CancelToken()),
          throwsA(
            isA<WebSearchException>().having(
              (error) => error.reason,
              'reason',
              WebSearchFailure.invalidResponse,
            ),
          ),
        );
      } finally {
        dio.close();
        logger.dispose();
      }
    },
  );

  for (final provider in [
    WebSearchProvider.searxng,
    WebSearchProvider.deepseek,
  ]) {
    test('cancelling ${provider.name} search interrupts the request', () async {
      final started = Completer<void>();
      final dio = searchTestDio((options, cancel) async {
        started.complete();
        await cancel;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
        );
      });
      final logger = AppLogger();
      final token = CancelToken();
      try {
        final result = WebSearchService(dio: dio, logger: logger).search(
          'query',
          service: SearchServiceConfig(
            id: 'self',
            name: 'Self',
            provider: provider,
            baseUrl: 'https://search.example',
            apiKey: 'test-key',
          ),
          cancelToken: token,
        );
        final assertion = expectLater(result, throwsA(isA<DioException>()));
        await started.future;
        token.cancel('stopped');
        await assertion;
      } finally {
        dio.close();
        logger.dispose();
      }
    });
  }
}
