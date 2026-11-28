import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/services/server_custom_args_parser.dart';

void main() {
  const parser = ServerCustomArgsParser();

  test('empty input and whitespace add no arguments', () {
    expect(parser.parse(''), isEmpty);
    expect(parser.parse(' \t\r\n '), isEmpty);
  });

  test('spaces and newlines separate options and their values', () {
    expect(
      parser.parse(
        '  --threads-batch 4\r\n--ubatch-size\t128\n--no-context-shift ',
      ),
      ['--threads-batch', '4', '--ubatch-size', '128', '--no-context-shift'],
    );
  });

  test('quotes keep spaces, Unicode and empty values in one argument', () {
    expect(
      parser.parse(
        '''--chat-template-file "/storage/模板/my template.jinja" --grammar 'root ::= "a b"' --value ""''',
      ),
      [
        '--chat-template-file',
        '/storage/模板/my template.jinja',
        '--grammar',
        'root ::= "a b"',
        '--value',
        '',
      ],
    );
    expect(parser.parse('--value pre" with spaces"post'), [
      '--value',
      'pre with spacespost',
    ]);
  });

  test('escaping preserves literal quotes and ordinary quoted backslashes', () {
    expect(
      parser.parse(
        r'''--value a\ b --other "say \"hello\"" --path "C:\models\template.jinja" --literal 'a\b' ''',
      ),
      [
        '--value',
        'a b',
        '--other',
        'say "hello"',
        '--path',
        r'C:\models\template.jinja',
        '--literal',
        r'a\b',
      ],
    );
  });

  test('backslash-newline continues a line without adding a token', () {
    expect(parser.parse('--threads-batch \\\r\n4 \\\n--value "a\\\nb"'), [
      '--threads-batch',
      '4',
      '--value',
      'ab',
    ]);
  });

  test('shell syntax stays literal and unknown options reach llama.cpp', () {
    expect(
      parser.parse(
        r'''--future-option '$HOME $(echo x) `cmd` ; | >' --ctx-size=8192''',
      ),
      ['--future-option', r'$HOME $(echo x) `cmd` ; | >', '--ctx-size=8192'],
    );
    expect(parser.parse('--device HTP0 --mmproj-offload --port-extra 1'), [
      '--device',
      'HTP0',
      '--mmproj-offload',
      '--port-extra',
      '1',
    ]);
  });

  test('repeated options retain their order for native parsing', () {
    expect(parser.parse('--ctx-size 8192 -c 16384 --lora one --lora two'), [
      '--ctx-size',
      '8192',
      '-c',
      '16384',
      '--lora',
      'one',
      '--lora',
      'two',
    ]);
  });

  for (final input in ['--value "unfinished', "--value 'unfinished"]) {
    test('rejects unclosed quote in $input', () {
      expect(
        () => parser.parse(input),
        throwsA(_error(ServerCustomArgsError.unclosedQuote)),
      );
    });
  }

  test(
    'rejects dangling escape and null characters without exposing input',
    () {
      expect(
        () => parser.parse('--value secret\\'),
        throwsA(_error(ServerCustomArgsError.trailingEscape)),
      );
      expect(
        () => parser.parse('--value secret\x00value'),
        throwsA(
          _error(ServerCustomArgsError.nullCharacter).having(
            (error) => error.toString(),
            'diagnostic',
            isNot(contains('secret')),
          ),
        ),
      );
    },
  );

  test('protected aliases identify the option without its private value', () {
    for (final entry in {
      '-hf private-repo': '--hf-repo',
      '--api_key=private-key': '--api-key',
      '--no_mmproj_auto': '--no-mmproj-auto',
      '--ssl-key-file private.pem': '--ssl-key-file',
    }.entries) {
      expect(
        () => parser.parse(entry.key),
        throwsA(
          _error(
            ServerCustomArgsError.protectedArgument,
          ).having((error) => error.argument, 'canonical option', entry.value),
        ),
      );
    }
  });

  test('rejects app-owned options, aliases and alternative model sources', () {
    for (final option in [
      '--host',
      '--port',
      '--api-key',
      '--api-key-file',
      '--ssl-key-file',
      '--ssl-cert-file',
      '-m',
      '--model',
      '-mu',
      '--model-url',
      '-dr',
      '--docker-repo',
      '-hf',
      '-hfr',
      '--hf-repo',
      '-hff',
      '--hf-file',
      '-a',
      '--alias',
      '-mm',
      '--mmproj',
      '-mmu',
      '--mmproj-url',
      '--mmproj-auto',
      '--no-mmproj',
      '--no-mmproj-auto',
      '--models-dir',
      '--models-preset',
      '--api_key',
      '--model_url',
      '--no_mmproj_auto',
      '--port=9001',
      '-m=other.gguf',
      '--api_key=private-key',
    ]) {
      expect(
        () => parser.parse('$option private-value'),
        throwsA(
          _error(ServerCustomArgsError.protectedArgument).having(
            (error) => error.argument,
            'canonical option for $option',
            startsWith('--'),
          ),
        ),
        reason: option,
      );
    }
  });
}

TypeMatcher<ServerCustomArgsException> _error(ServerCustomArgsError reason) =>
    isA<ServerCustomArgsException>().having(
      (error) => error.reason,
      'reason',
      reason,
    );
