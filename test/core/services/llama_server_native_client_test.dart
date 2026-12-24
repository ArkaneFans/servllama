import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/services/llama_server_native_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/llama_native');
  late StreamController<Object?> events;
  late LlamaServerNativeClient client;
  late AppLogger logger;
  late List<MethodCall> calls;
  late Future<Object?> Function(MethodCall) handler;
  var id = 0;

  setUp(() {
    id = 0;
    events = StreamController<Object?>.broadcast(sync: true);
    logger = AppLogger();
    calls = [];
    handler = (call) async => switch (call.method) {
      'start' => {
        'accepted': true,
        'hasResources': true,
        'runId': (call.arguments as Map)['runId'],
      },
      'stop' => {'stopped': true, 'hasResources': false},
      'snapshot' => {'hasResources': false},
      _ => null,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call);
          return handler(call);
        });
    client = LlamaServerNativeClient(
      channel: channel,
      events: events.stream,
      logger: logger,
      runIdFactory: () => ++id,
      operationTimeout: const Duration(milliseconds: 30),
    );
  });
  tearDown(() async {
    await client.dispose();
    await events.close();
    logger.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<bool> start([LlamaCppBackend backend = LlamaCppBackend.hexagon]) =>
      client.start(
        backend: backend,
        args: ['--model', '/private/model.gguf', '--api-key', 'secret-key'],
      );

  test('forwards environment overrides to both probe and start', () async {
    const environment = {'GGML_HEXAGON_POWER_MODE': 'balanced', 'EMPTY': ''};
    handler = (call) async => call.method == 'probe'
        ? 'Available devices:\n  HTP0: Hexagon\n'
        : {'accepted': true, 'hasResources': true, 'runId': 1};
    expect(await client.probe(environment: environment), contains('HTP0'));
    expect((calls.last.arguments as Map)['environment'], environment);
    expect(
      await client.start(
        backend: LlamaCppBackend.hexagon,
        args: ['--model', 'model.gguf'],
        environment: environment,
      ),
      isTrue,
    );
    expect((calls.last.arguments as Map)['environment'], environment);
  });

  test(
    'forwards OpenCL through JNI and confirms stop before releasing ownership',
    () async {
      final states = <bool>[];
      final subscription = client.runningStateStream.listen(states.add);
      addTearDown(subscription.cancel);
      expect(await start(LlamaCppBackend.opencl), isTrue);
      expect(client.hasResources, isTrue);
      expect((calls.single.arguments as Map)['backend'], 'opencl');
      expect(await client.stop(), isTrue);
      expect(client.hasResources, isFalse);
      expect(states, [true, false]);
      expect(
        logger.entriesFor(LogChannel.server).map((e) => e.message).join(),
        isNot(contains('secret-key')),
      );
    },
  );

  test('fast native exit before start reply cannot resurrect a run', () async {
    handler = (call) async {
      if (call.method == 'start') {
        events.add({'state': 'exited', 'runId': 1, 'exitCode': 64});
        return {'accepted': true, 'hasResources': true, 'runId': 1};
      }
      return {'hasResources': false};
    };
    expect(await start(), isFalse);
    expect(client.hasResources, isFalse);
  });

  test('stale native exit cannot clear a successor', () async {
    expect(await start(), isTrue);
    events.add({'state': 'exited', 'runId': 1, 'exitCode': 0});
    expect(await start(LlamaCppBackend.opencl), isTrue);
    events.add({'state': 'exited', 'runId': 1, 'exitCode': 0});
    expect(client.hasResources, isTrue);
    expect(await client.stop(), isTrue);
    expect((calls.last.arguments as Map)['runId'], 2);
  });

  test(
    'stop timeout retains resources, blocks another start and permits retry',
    () async {
      expect(await start(), isTrue);
      handler = (call) async => {
        'stopped': false,
        'hasResources': true,
        'runId': 1,
        'error': 'native_stop_timeout',
      };
      expect(await client.stop(), isFalse);
      expect(client.hasResources, isTrue);
      expect(await start(LlamaCppBackend.opencl), isFalse);
      expect(calls.where((c) => c.method == 'start'), hasLength(1));
      handler = (call) async => {'stopped': true, 'hasResources': false};
      expect(await client.stop(), isTrue);
      expect(client.hasResources, isFalse);
    },
  );

  test(
    'lost stop and snapshot replies retain the owner until native completion',
    () async {
      expect(await start(), isTrue);
      handler = (call) async => throw PlatformException(
        code: 'control_failed',
        message: 'secret-key /private/model.gguf',
      );
      expect(await client.stop(), isFalse);
      expect(client.hasResources, isTrue);
      events.add({'state': 'exited', 'runId': 1, 'exitCode': 0});
      expect(client.hasResources, isFalse);
      final logs = logger
          .entriesFor(LogChannel.server)
          .map((e) => e.message)
          .join();
      expect(logs, isNot(contains('secret-key')));
      expect(logs, isNot(contains('/private')));
    },
  );

  test(
    'uncertain start retains ownership while the host reports a live run',
    () async {
      handler = (call) async {
        if (call.method == 'start') throw PlatformException(code: 'lost_reply');
        return {'hasResources': true, 'runId': 1};
      };
      expect(await start(), isFalse);
      expect(client.hasResources, isTrue);
      handler = (call) async => {'stopped': true, 'hasResources': false};
      expect(await client.stop(), isTrue);
    },
  );

  test('confirmed failed start releases ownership', () async {
    handler = (call) async => {
      'accepted': false,
      'hasResources': false,
      'error': 'native_unavailable',
    };
    expect(await start(), isFalse);
    expect(client.hasResources, isFalse);
  });

  test('a channel timeout cannot release an unconfirmed native run', () async {
    final pending = Completer<Object?>();
    handler = (call) async {
      if (call.method == 'start') return pending.future;
      throw PlatformException(code: 'snapshot_failed');
    };
    expect(await start(), isFalse);
    expect(client.hasResources, isTrue);
    events.add({'state': 'exited', 'runId': 1, 'exitCode': 130});
    pending.complete({'accepted': true, 'hasResources': false});
    await Future<void>.delayed(Duration.zero);
    expect(client.hasResources, isFalse);
  });

  test('CPU is rejected before any JNI request', () async {
    await expectLater(start(LlamaCppBackend.cpu), throwsArgumentError);
    expect(calls, isEmpty);
    expect(client.hasResources, isFalse);
  });

  test(
    'native log batches appear on the server channel with their levels',
    () async {
      final live = <AppLogEntry>[];
      final subscription = logger.streamFor(LogChannel.server).listen(live.add);
      addTearDown(subscription.cancel);
      expect(await start(), isTrue);
      events.add({
        'state': 'logs',
        'runId': 1,
        'entries': [
          {'level': 0, 'message': 'ggml-hexagon: initializing kernel'},
          {'level': 1, 'message': 'load_tensors: offloading 36 layers to HTP0'},
          {'level': 2, 'message': '模型元数据：上下文大小已调整'},
          {'level': 3, 'message': 'ggml-hexagon: kernel failed'},
        ],
      });

      expect(live.map((e) => e.level), [
        LogLevel.debug,
        LogLevel.info,
        LogLevel.warning,
        LogLevel.error,
      ]);
      expect(
        logger.entriesFor(LogChannel.server).last.message,
        'ggml-hexagon: kernel failed',
      );
      expect(client.hasResources, isTrue);
    },
  );

  test('logs emitted before a failed start reply remain available', () async {
    handler = (call) async {
      events.add({
        'state': 'logs',
        'runId': 1,
        'entries': [
          {'level': 3, 'message': 'ggml-hexagon: initialization failed'},
        ],
      });
      events.add({'state': 'exited', 'runId': 1, 'exitCode': 70});
      return {'accepted': true, 'hasResources': true, 'runId': 1};
    };

    expect(await start(), isFalse);
    expect(
      logger.entriesFor(LogChannel.server).first.message,
      'ggml-hexagon: initialization failed',
    );
    expect(client.hasResources, isFalse);
  });

  test('stale log batches cannot enter a successor run', () async {
    expect(await start(), isTrue);
    events.add({'state': 'exited', 'runId': 1, 'exitCode': 0});
    expect(await start(), isTrue);
    events.add({
      'state': 'logs',
      'runId': 1,
      'entries': [
        {'level': 3, 'message': 'stale model error'},
      ],
    });
    events.add({
      'state': 'logs',
      'runId': 2,
      'entries': [
        {'level': 1, 'message': 'current model ready'},
      ],
    });

    final logs = logger.entriesFor(LogChannel.server);
    expect(logs.any((entry) => entry.message == 'stale model error'), isFalse);
    expect(logs.last.message, 'current model ready');
    expect(client.hasResources, isTrue);
  });

  test(
    'final stop logs arrive before cleanup and late logs are ignored',
    () async {
      expect(await start(), isTrue);
      handler = (call) async {
        events.add({
          'state': 'logs',
          'runId': 1,
          'entries': [
            {'level': 1, 'message': 'ggml-hexagon: releasing context'},
          ],
        });
        return {'stopped': true, 'hasResources': false};
      };
      expect(await client.stop(), isTrue);
      events.add({
        'state': 'logs',
        'runId': 1,
        'entries': [
          {'level': 1, 'message': 'late diagnostic'},
        ],
      });

      expect(
        logger.entriesFor(LogChannel.server).last.message,
        'ggml-hexagon: releasing context',
      );
      expect(client.hasResources, isFalse);
    },
  );
}
