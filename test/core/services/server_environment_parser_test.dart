import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/services/server_environment_parser.dart';

void main() {
  const parser = ServerEnvironmentParser();
  test(
    'parses literal values, empty assignments, comments and later overrides',
    () {
      expect(
        parser.parse('''
# Native settings
GGML_HEXAGON_POWER_MODE=burst
PATH_HINT=/data/my libraries
LITERAL="quoted" \$HOME=a
EMPTY=
GGML_HEXAGON_POWER_MODE=balanced
'''),
        {
          'GGML_HEXAGON_POWER_MODE': 'balanced',
          'PATH_HINT': '/data/my libraries',
          'LITERAL': '"quoted" \$HOME=a',
          'EMPTY': '',
        },
      );
      expect(parser.parse('A=one\r\nB= two '), {'A': 'one', 'B': ' two '});
    },
  );
  test('reports invalid assignment lines without including values', () {
    for (final line in [
      'missing',
      '=value',
      '1NAME=value',
      'BAD-NAME=value',
      'NAME=bad\u0000value',
    ]) {
      expect(
        () => parser.parse('VALID=yes\n$line'),
        throwsA(
          isA<ServerEnvironmentException>().having((e) => e.line, 'line', 2),
        ),
      );
    }
  });
  test('empty input contains no overrides', () {
    expect(parser.parse(' \n# comment'), isEmpty);
  });
}
