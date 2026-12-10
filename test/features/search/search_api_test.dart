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

  test('cancelling API search interrupts the request', () async {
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
        service: const SearchServiceConfig(
          id: 'self',
          name: 'Self',
          provider: WebSearchProvider.searxng,
          baseUrl: 'https://search.example',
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
