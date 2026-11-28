import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/services/llama_server_log_redactor.dart';

void main() {
  test(
    'masks credentials, paths and inline content while retaining diagnostics',
    () {
      final redactor = LlamaServerLogRedactor([
        '--model',
        '/models/alpha/model.gguf',
        '--api-key',
        'private-api-key',
        '-hft',
        'private-hf-token',
        '--chat-template-file',
        'my template.jinja',
        '--grammar',
        'root ::= "private phrase"',
        '--cache-type-k',
        'q8_0',
        '--ctx-size',
        '8192',
      ]);
      final output = redactor.redact(
        'failed to open /models/alpha/model.gguf; token private-hf-token; '
        'key private-api-key; my template.jinja; root ::= "private phrase"; '
        'cache q8_0; context 8192',
      );
      expect(output, contains('failed to open [REDACTED]'));
      expect(output, contains('cache q8_0; context 8192'));
      for (final privateValue in [
        '/models/alpha/model.gguf',
        'private-api-key',
        'private-hf-token',
        'my template.jinja',
        'private phrase',
      ]) {
        expect(output, isNot(contains(privateValue)));
      }
    },
  );

  test('masks equals-form secrets and overlapping paths in native errors', () {
    final redactor = LlamaServerLogRedactor([
      '--custom-token=private-token',
      '--unknown-path=/models/alpha',
      '--lora',
      '/models/alpha/adapter.gguf',
    ]);
    expect(
      redactor.redact(
        '--custom-token=private-token /models/alpha/adapter.gguf /models/alpha',
      ),
      '--custom-token=[REDACTED] [REDACTED] [REDACTED]',
    );
  });

  test(
    'masks individual API keys when native output separates a configured list',
    () {
      final redactor = LlamaServerLogRedactor([
        '--api-key',
        'private-key-one, private-key-two',
      ]);
      expect(
        redactor.redact('private-key-one private-key-two'),
        '[REDACTED] [REDACTED]',
      );
    },
  );

  test(
    'private values remain scoped to the process that emitted the output',
    () {
      final first = LlamaServerLogRedactor(['--model', 'first.gguf']);
      final second = LlamaServerLogRedactor(['--model', 'second.gguf']);
      expect(first.redact('first.gguf second.gguf'), '[REDACTED] second.gguf');
      expect(second.redact('first.gguf second.gguf'), 'first.gguf [REDACTED]');
    },
  );

  test(
    'line buffering masks values split across native output chunks',
    () async {
      final redactor = LlamaServerLogRedactor(['--hf-token', 'private-token']);
      final messages = await Stream.fromIterable([
        'failed: private-',
        'token\nready\n',
      ]).transform(const LineSplitter()).map(redactor.redact).toList();
      expect(messages, ['failed: [REDACTED]', 'ready']);
    },
  );

  test('masks multiline inline content printed as separate native lines', () {
    final redactor = LlamaServerLogRedactor([
      '--chat-template',
      '{{ private_header }}\n{{ private_body }}',
    ]);
    expect(
      redactor.redact('template: {{ private_header }}'),
      'template: [REDACTED]',
    );
    expect(redactor.redact('{{ private_body }}'), '[REDACTED]');
  });
}
