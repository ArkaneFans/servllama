import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/database/app_database.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/search/models/search_service_config.dart';
import 'package:servllama/features/search/repositories/search_repository.dart';
import 'package:servllama/features/agent/repositories/agent_repository.dart';
import 'package:servllama/features/agent/services/agent_tool_service.dart';
import 'package:servllama/features/agent/services/web_search_service.dart';
import 'package:servllama/features/assistants/models/assistant.dart';
import 'package:servllama/features/assistants/repositories/assistant_repository.dart';
import 'package:servllama/features/chat/models/ai_turn.dart';
import 'package:servllama/features/chat/models/chat_run_config.dart';

import 'web_search_test_support.dart';
import '../../support/agent_database_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late Directory dir;
  late AgentToolService service;
  late AssistantRepository assistants;
  late Dio dio;
  late AppLogger logger;
  late Assistant assistant;
  late ToolSession session;
  late CancelToken token;
  late int requests;
  Completer<void>? delayed, started;

  ChatRunConfig config({
    bool tools = true,
    SearchServiceConfig? searchService,
  }) => ChatRunConfig(
    assistant: assistant,
    connection: AiConnection(
      id: 'local',
      name: 'local',
      protocol: AiProtocol.openai,
      baseUrl: 'http://127.0.0.1:9999/v1',
      models: ['model'],
      modelCapabilities: {'model': ModelCapabilities(supportsTools: tools)},
    ),
    key: '',
    modelId: 'model',
    isLocal: true,
    search: SearchExecutionConfig(
      searchService ??
          const SearchServiceConfig(
            id: 'bing',
            name: 'Bing',
            provider: WebSearchProvider.bing,
          ),
      maxResults: 3,
    ),
  );
  Future<void> reopen(String id, {bool tools = true}) async {
    await session.close();
    token = CancelToken();
    await seedAgentRun(db, id);
    session = await service.open(
      id,
      'conversation',
      config(tools: tools),
      token,
    );
  }

  setUp(() async {
    db = AppDatabase.memory();
    dir = await Directory.systemTemp.createTemp('web-search-agent');
    logger = AppLogger();
    requests = 0;
    delayed = null;
    started = null;
    dio = searchTestDio((request, cancelled) async {
      requests++;
      if (delayed != null) {
        started!.complete();
        await Future.any([delayed!.future, cancelled!]);
      }
      if (request.uri.host == 'api.deepseek.com' ||
          request.uri.host == 'search.example') {
        return ResponseBody.fromString(
          jsonEncode({
            'results': [
              {
                'title': 'Search result',
                'url': 'https://docs.example/guide',
                'summary': 'Detailed summary',
                'content': 'Search excerpt',
              },
            ],
          }),
          200,
        );
      }
      return searchHtml(bingSearchFixture);
    });
    service = AgentToolService(
      AgentRepository(db),
      dir,
      logger: logger,
      webSearch: WebSearchService(dio: dio, logger: logger),
    );
    assistants = AssistantRepository(db);
    assistant = const Assistant(
      id: 'assistant',
      name: 'Assistant',
      searchEnabled: true,
    );
    await assistants.saveAssistant(assistant);
    await SearchRepository(db).initialize();
    token = CancelToken();
    await seedAgentRun(db, 'run');
    session = await service.open('run', 'conversation', config(), token);
  });
  tearDown(() async {
    if (delayed != null && !delayed!.isCompleted) delayed!.complete();
    await session.close();
    service.dispose();
    dio.close();
    logger.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  const call = AiToolCall(
    id: 'search',
    name: 'web_search',
    arguments: {'query': 'documentation'},
  );

  test(
    'search uses an authorized run snapshot and durable receipt without approval',
    () async {
      expect(session.definitions.any((t) => t.name == 'web_search'), isTrue);
      final result = await session.invoke(call);
      expect(result.isError, isFalse);
      expect(service.pendingCount, 0);
      expect(
        (jsonDecode(result.text)['items'] as List).single['url'],
        'https://docs.example/guide',
      );
      final receipt = (await service.repository.history('conversation')).single;
      expect(receipt.state, 'succeeded');
      expect(receipt.payload, isNot(contains('search')));
      expect(jsonDecode(result.text), isNot(contains('provider')));
      expect(config().snapshot()['assistant']['searchEnabled'], isTrue);
      expect(config().snapshot(), isNot(contains('search')));
      expect((await session.invoke(call)).text, result.text);
      expect(requests, 1);
    },
  );

  test(
    'search is never exposed without the assistant grant or provider tool support',
    () async {
      assistant = assistant.changed({'searchEnabled': false});
      await assistants.saveAssistant(assistant);
      await reopen('disabled');
      expect(session.definitions, isEmpty);
      expect((await session.invoke(call)).isError, isTrue);
      expect(requests, 0);
      assistant = assistant.changed({'searchEnabled': true});
      await assistants.saveAssistant(assistant);
      await reopen('unsupported', tools: false);
      expect(session.definitions, isEmpty);
      expect((await session.invoke(call)).isError, isTrue);
      expect(requests, 0);
    },
  );

  test(
    'DeepSeek exposes its query limit and records ordinary search results',
    () async {
      const deepseek = SearchServiceConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        provider: WebSearchProvider.deepseek,
        apiKey: 'test-key',
      );
      await SearchRepository(db).save(deepseek);
      await session.close();
      token = CancelToken();
      await seedAgentRun(db, 'deepseek-run');
      final run = config(searchService: deepseek);
      session = await service.open('deepseek-run', 'conversation', run, token);
      final schema = session.definitions
          .singleWhere((tool) => tool.name == 'web_search')
          .schema;
      expect(schema['properties']['query']['maxLength'], 128);
      final result = await session.invoke(call);
      expect(result.isError, isFalse);
      expect(
        (jsonDecode(result.text)['items'] as List).single['snippet'],
        'Detailed summary',
      );
      expect(run.snapshot(), isNot(contains('search')));
      final receipt = (await service.repository.history('conversation')).single;
      expect(receipt.state, 'succeeded');
      expect(jsonEncode(receipt.payload), isNot(contains('test-key')));
      final unicode = await session.invoke(
        AiToolCall(
          id: 'unicode-query',
          name: 'web_search',
          arguments: {'query': '😀' * 128},
        ),
      );
      expect(unicode.isError, isFalse);
      final invalid = await session.invoke(
        AiToolCall(
          id: 'too-long',
          name: 'web_search',
          arguments: {'query': 'x' * 129},
        ),
      );
      expect(invalid.isError, isTrue);
      expect(requests, 2);
    },
  );

  test(
    'SearXNG authentication stays out of run snapshots and search receipts',
    () async {
      const searxng = SearchServiceConfig(
        id: 'self',
        name: 'SearXNG',
        provider: WebSearchProvider.searxng,
        baseUrl: 'https://search.example',
        engines: 'google,duckduckgo',
        language: 'zh-CN',
        username: 'demo',
        password: 'private-search-password',
      );
      await SearchRepository(db).save(searxng);
      await session.close();
      token = CancelToken();
      await seedAgentRun(db, 'searxng-run');
      final run = config(searchService: searxng);
      session = await service.open('searxng-run', 'conversation', run, token);
      final result = await session.invoke(call);
      expect(result.isError, isFalse);
      expect(
        (jsonDecode(result.text)['items'] as List).single['snippet'],
        'Search excerpt',
      );
      final receipt = (await service.repository.history('conversation')).single;
      expect(receipt.state, 'succeeded');
      expect(
        jsonEncode(run.snapshot()),
        isNot(contains('private-search-password')),
      );
      expect(
        jsonEncode(receipt.payload),
        isNot(contains('private-search-password')),
      );
      expect(jsonDecode(result.text), isNot(contains('username')));
    },
  );

  test(
    'global provider changes apply next run and do not redirect an active search',
    () async {
      delayed = Completer<void>();
      started = Completer<void>();
      final result = session.invoke(call);
      await started!.future;
      await SearchRepository(db).select('duckduckgo');
      await service.revalidate();
      expect(token.isCancelled, isFalse);
      delayed!.complete();
      expect((await result).isError, isFalse);
      expect(
        (await SearchRepository(db).execution())!.service.id,
        'duckduckgo',
      );
      expect(config().search!.service.id, 'bing');
    },
  );

  test('revoking the assistant switch cancels a pending search', () async {
    delayed = Completer<void>();
    started = Completer<void>();
    final expectation = expectLater(
      session.invoke(call),
      throwsA(isA<DioException>()),
    );
    await started!.future;
    await assistants.saveAssistant(assistant.changed({'searchEnabled': false}));
    await service.revalidate();
    await expectation;
    expect(token.isCancelled, isTrue);
    expect(requests, 1);
    expect(
      (await service.repository.history('conversation')).single.state,
      'cancelled',
    );
  });

  test(
    'deleting the service returns a tool error without issuing a request',
    () async {
      await SearchRepository(db).delete('bing');
      expect((await session.invoke(call)).isError, isTrue);
      expect(requests, 0);
      expect(
        (await service.repository.history('conversation')).single.state,
        'failed',
      );
    },
  );
}
