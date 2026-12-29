import 'package:servllama/core/models/llama_cpp_backend.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:servllama/core/services/server_custom_args_parser.dart';

class ServerLaunchArgsBuilder {
  const ServerLaunchArgsBuilder();

  /// Formats argv for display/copy while preserving spaces and literal quotes.
  static String formatCommand(
    String executable,
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) {
    final plainArgument = RegExp(r'^[a-zA-Z0-9_./:@%+=,-]+$');
    String quote(String value) => plainArgument.hasMatch(value)
        ? value
        : "'${value.replaceAll("'", r"'\''")}'";
    return [
      ...environment.entries.map(
        (entry) => '${entry.key}=${quote(entry.value)}',
      ),
      ...[executable, ...arguments].map(quote),
    ].join(' ');
  }

  List<String> build(
    ServerLaunchSettings settings, {
    required String modelPath,
    required String modelAlias,
    String? mmprojPath,
    LlamaCppBackend offloadBackend = LlamaCppBackend.cpu,
    String? offloadDeviceName,
  }) {
    final args = <String>[
      '--host',
      settings.host,
      '--port',
      '${settings.port}',
      '--model',
      modelPath,
      '--alias',
      modelAlias,
      '--ctx-size',
      '${settings.contextSize}',
      '--batch-size',
      '${settings.batchSize}',
      '--threads',
      '${settings.cpuThreads}',
      '--parallel',
      '${settings.parallelSlots}',
      '--image-max-tokens',
      '${settings.imageMaxTokens}',
      '--flash-attn',
      settings.flashAttentionMode.cliValue,
      '--cache-type-k',
      settings.cacheTypeK.cliValue,
      '--cache-type-v',
      settings.cacheTypeV.cliValue,
    ];
    if (settings.embeddingMode) {
      args.add('--embeddings');
      if (settings.embeddingPooling != EmbeddingPooling.auto) {
        args
          ..add('--pooling')
          ..add(settings.embeddingPooling.name);
      }
    }
    if (mmprojPath != null && mmprojPath.isNotEmpty) {
      args
        ..add('--mmproj')
        ..add(mmprojPath);
    }
    if (!settings.useMmap) {
      // Lazy tensors can still be mapped independently of the main weights.
      args.addAll(['--load-mode', 'none', '--lazy-mode', 'off']);
    } else if (settings.lazyMode == LlamaLazyMode.on) {
      // Keep the n-gram table file-backed even when layers run on a device.
      args.addAll([
        '--load-mode',
        'mmap',
        '--lazy-mode',
        'on',
        '--override-tensor',
        'per_layer_token_embd=CPU',
      ]);
    } else if (settings.lazyMode == LlamaLazyMode.off) {
      args.addAll(['--lazy-mode', 'off']);
    }
    if (settings.apiKey.isNotEmpty) {
      args
        ..add('--api-key')
        ..add(settings.apiKey);
    }
    if (settings.logEnabled) {
      args
        ..add('--log-verbosity')
        ..add('${settings.logLevel.cliValue}');
    } else {
      args.add('--log-disable');
    }
    args.addAll(_offloadArgs(settings, offloadBackend, offloadDeviceName));
    args.addAll(const ServerCustomArgsParser().parse(settings.customArgs));

    return args;
  }

  List<String> _offloadArgs(
    ServerLaunchSettings settings,
    LlamaCppBackend backend,
    String? deviceName,
  ) {
    switch (backend) {
      case LlamaCppBackend.cpu:
        return const <String>['--device', 'none'];
      case LlamaCppBackend.opencl:
      case LlamaCppBackend.hexagon:
        final fallback = backend == LlamaCppBackend.opencl
            ? 'GPUOpenCL'
            : 'HTP0';
        return <String>[
          '--device',
          (deviceName == null || deviceName.isEmpty) ? fallback : deviceName,
          '-ngl',
          '${settings.llamaCppGpuLayers}',
        ];
    }
  }
}
