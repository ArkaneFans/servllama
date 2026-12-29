import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:servllama/core/services/server_custom_args_parser.dart';
import 'package:servllama/core/services/server_launch_args_builder.dart';

void main() {
  group('ServerLaunchArgsBuilder', () {
    test('command previews include quoted literal environment assignments', () {
      expect(
        ServerLaunchArgsBuilder.formatCommand(
          '/bin/llama-server',
          ['--model', 'model.gguf'],
          environment: {
            'GGML_HEXAGON_POWER_MODE': 'balanced',
            'PATH_HINT': '/data/my libraries',
            'EMPTY': '',
          },
        ),
        "GGML_HEXAGON_POWER_MODE=balanced PATH_HINT='/data/my libraries' EMPTY='' /bin/llama-server --model model.gguf",
      );
    });
    const builder = ServerLaunchArgsBuilder();
    const modelPath = '/app/models/qwen/model.gguf';
    const modelAlias = 'qwen';

    test('formatted commands preserve literal argv when copied', () {
      const executable = '/native libs/libllama-server.so';
      const arguments = [
        '--chat-template-file',
        r'C:\templates\my template.jinja',
        '--grammar',
        "root ::= 'hello'\n",
        '--chat-template',
        r'$HOME `literal`',
        '--empty-option',
        '',
      ];
      final command = ServerLaunchArgsBuilder.formatCommand(
        executable,
        arguments,
      );
      expect(const ServerCustomArgsParser().parse(command), [
        executable,
        ...arguments,
      ]);
      expect(command, startsWith("'/native libs/libllama-server.so' "));
    });

    test('builds default args without optional flags', () {
      expect(
        builder.build(
          const ServerLaunchSettings(),
          modelPath: modelPath,
          modelAlias: modelAlias,
        ),
        <String>[
          '--host',
          '127.0.0.1',
          '--port',
          '8080',
          '--model',
          modelPath,
          '--alias',
          modelAlias,
          '--ctx-size',
          '4096',
          '--batch-size',
          '2048',
          '--threads',
          ServerLaunchSettings.defaultCpuThreads.toString(),
          '--parallel',
          '1',
          '--image-max-tokens',
          '${ServerLaunchSettings.defaultImageMaxTokens}',
          '--flash-attn',
          'off',
          '--cache-type-k',
          'f16',
          '--cache-type-v',
          'f16',
          '--log-verbosity',
          '3',
          '--device',
          'none',
        ],
      );
    });

    test('reads the embedding table on demand alongside device offload', () {
      final args = builder.build(
        const ServerLaunchSettings(lazyMode: LlamaLazyMode.on),
        modelPath: modelPath,
        modelAlias: modelAlias,
        offloadBackend: LlamaCppBackend.hexagon,
      );
      expect(
        args,
        containsAllInOrder([
          '--load-mode',
          'mmap',
          '--lazy-mode',
          'on',
          '--override-tensor',
          'per_layer_token_embd=CPU',
          '--device',
          'HTP0',
        ]),
      );
    });

    test('custom scalar options can still override lazy reads on CPU', () {
      final args = builder.build(
        const ServerLaunchSettings(
          lazyMode: LlamaLazyMode.on,
          customArgs: '--load-mode none --lazy-mode off',
        ),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(
        args,
        containsAllInOrder([
          '--load-mode',
          'mmap',
          '--lazy-mode',
          'on',
          '--device',
          'none',
          '--load-mode',
          'none',
          '--lazy-mode',
          'off',
        ]),
      );
    });

    test('disabling mmap takes priority over a saved lazy mode', () {
      const settings = ServerLaunchSettings(lazyMode: LlamaLazyMode.on);
      final args = builder.build(
        settings.copyWith(useMmap: false),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(
        args,
        containsAllInOrder(['--load-mode', 'none', '--lazy-mode', 'off']),
      );
      expect(args, isNot(contains('--override-tensor')));
      expect(args, isNot(contains('on')));
    });

    test('can keep embeddings resident with mmap still enabled', () {
      final args = builder.build(
        const ServerLaunchSettings(lazyMode: LlamaLazyMode.off),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(args, containsAllInOrder(['--lazy-mode', 'off']));
      expect(args, isNot(contains('--load-mode')));
      expect(args, isNot(contains('--override-tensor')));
    });

    test('includes optional flags when configured', () {
      final settings = ServerLaunchSettings(
        listenMode: ServerListenMode.allInterfaces,
        port: 11434,
        apiKey: 'secret',
        contextSize: 8192,
        cpuThreads: 8,
        batchSize: 1024,
        parallelSlots: 4,
        imageMaxTokens: 2048,
        flashAttentionMode: FlashAttentionMode.enabled,
        useMmap: false,
        logLevel: ServerLogLevel.debug,
      );

      expect(
        builder.build(
          settings,
          modelPath: modelPath,
          modelAlias: modelAlias,
          mmprojPath: '/app/models/qwen/mmproj.gguf',
        ),
        <String>[
          '--host',
          '0.0.0.0',
          '--port',
          '11434',
          '--model',
          modelPath,
          '--alias',
          modelAlias,
          '--ctx-size',
          '8192',
          '--batch-size',
          '1024',
          '--threads',
          '8',
          '--parallel',
          '4',
          '--image-max-tokens',
          '2048',
          '--flash-attn',
          'on',
          '--cache-type-k',
          'f16',
          '--cache-type-v',
          'f16',
          '--mmproj',
          '/app/models/qwen/mmproj.gguf',
          '--load-mode',
          'none',
          '--lazy-mode',
          'off',
          '--api-key',
          'secret',
          '--log-verbosity',
          '5',
          '--device',
          'none',
        ],
      );
    });

    test(
      'disables llama-server logs without passing a verbosity threshold',
      () {
        const settings = ServerLaunchSettings(logEnabled: false);

        expect(
          builder.build(settings, modelPath: modelPath, modelAlias: modelAlias),
          <String>[
            '--host',
            '127.0.0.1',
            '--port',
            '8080',
            '--model',
            modelPath,
            '--alias',
            modelAlias,
            '--ctx-size',
            '4096',
            '--batch-size',
            '2048',
            '--threads',
            ServerLaunchSettings.defaultCpuThreads.toString(),
            '--parallel',
            '1',
            '--image-max-tokens',
            '${ServerLaunchSettings.defaultImageMaxTokens}',
            '--flash-attn',
            'off',
            '--cache-type-k',
            'f16',
            '--cache-type-v',
            'f16',
            '--log-disable',
            '--device',
            'none',
          ],
        );
      },
    );

    test('embedding mode leaves model-default pooling unspecified', () {
      final args = builder.build(
        const ServerLaunchSettings(embeddingMode: true),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(args, contains('--embeddings'));
      expect(args, isNot(contains('--pooling')));
    });

    for (final pooling in [
      EmbeddingPooling.last,
      EmbeddingPooling.mean,
      EmbeddingPooling.cls,
    ]) {
      test('embedding mode applies ${pooling.name} pooling', () {
        final args = builder.build(
          ServerLaunchSettings(embeddingMode: true, embeddingPooling: pooling),
          modelPath: modelPath,
          modelAlias: modelAlias,
        );
        expect(
          args,
          containsAllInOrder(['--embeddings', '--pooling', pooling.name]),
        );
      });
    }

    test('chat mode ignores the retained embedding pooling preference', () {
      final args = builder.build(
        const ServerLaunchSettings(embeddingPooling: EmbeddingPooling.last),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(args, isNot(contains('--embeddings')));
      expect(args, isNot(contains('--pooling')));
    });

    test('K and V types are independent and do not change Flash Attention', () {
      final args = builder.build(
        const ServerLaunchSettings(
          cacheTypeK: KvCacheType.q8_0,
          cacheTypeV: KvCacheType.q4_0,
        ),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(
        args,
        containsAllInOrder([
          '--flash-attn',
          'off',
          '--cache-type-k',
          'q8_0',
          '--cache-type-v',
          'q4_0',
        ]),
      );
    });

    test('uses the native iq4_nl name for the IQ4 cache type', () {
      final args = builder.build(
        const ServerLaunchSettings(
          cacheTypeK: KvCacheType.iq4Nl,
          cacheTypeV: KvCacheType.iq4Nl,
        ),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(
        args,
        containsAllInOrder([
          '--cache-type-k',
          'iq4_nl',
          '--cache-type-v',
          'iq4_nl',
        ]),
      );
    });

    test('offloads to OpenCL and Hexagon with gpu layers', () {
      expect(
        builder.build(
          const ServerLaunchSettings(),
          modelPath: modelPath,
          modelAlias: modelAlias,
          offloadBackend: LlamaCppBackend.opencl,
          offloadDeviceName: 'GPUOpenCL',
        ),
        containsAllInOrder(<String>['--device', 'GPUOpenCL', '-ngl', '99']),
      );
      expect(
        builder.build(
          const ServerLaunchSettings(llamaCppGpuLayers: 24),
          modelPath: modelPath,
          modelAlias: modelAlias,
          offloadBackend: LlamaCppBackend.hexagon,
        ),
        containsAllInOrder(<String>['--device', 'HTP0', '-ngl', '24']),
      );
    });

    test('appends custom options after all page and backend settings', () {
      final defaults = builder.build(
        const ServerLaunchSettings(),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      final args = builder.build(
        const ServerLaunchSettings(
          customArgs:
              '--ctx-size 8192\n--cache-type-k q8_0\n'
              '--chat-template-file "/templates/my template.jinja"',
        ),
        modelPath: modelPath,
        modelAlias: modelAlias,
      );
      expect(args.take(defaults.length), defaults);
      expect(args.skip(defaults.length), [
        '--ctx-size',
        '8192',
        '--cache-type-k',
        'q8_0',
        '--chat-template-file',
        '/templates/my template.jinja',
      ]);
    });

    test('blocks invalid saved custom arguments at the startup boundary', () {
      expect(
        () => builder.build(
          const ServerLaunchSettings(customArgs: '--port 9001'),
          modelPath: modelPath,
          modelAlias: modelAlias,
        ),
        throwsA(isA<ServerCustomArgsException>()),
      );
    });
  });
}
