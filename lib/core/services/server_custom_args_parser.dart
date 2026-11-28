enum ServerCustomArgsError {
  unclosedQuote,
  trailingEscape,
  nullCharacter,
  protectedArgument,
}

class ServerCustomArgsException implements Exception {
  const ServerCustomArgsException(this.reason, {this.argument});

  final ServerCustomArgsError reason;

  /// A canonical app-owned option, never a user-supplied argument value.
  final String? argument;

  @override
  String toString() => 'ServerCustomArgsException(${reason.name})';
}

/// Splits extra argv without invoking a shell or expanding variables.
/// Option support and value validation remain llama.cpp's responsibility.
class ServerCustomArgsParser {
  const ServerCustomArgsParser();

  static final _whitespace = RegExp(r'\s');

  // Keep connection identity and the primary model in the existing app owners.
  // Aliases match the bundled llama.cpp v1.0.0 parser.
  static const _protectedOptions = <String, String>{
    '--host': '--host',
    '--port': '--port',
    '--api-key': '--api-key',
    '--api-key-file': '--api-key-file',
    '--ssl-key-file': '--ssl-key-file',
    '--ssl-cert-file': '--ssl-cert-file',
    '-m': '--model',
    '--model': '--model',
    '-mu': '--model-url',
    '--model-url': '--model-url',
    '-dr': '--docker-repo',
    '--docker-repo': '--docker-repo',
    '-hf': '--hf-repo',
    '-hfr': '--hf-repo',
    '--hf-repo': '--hf-repo',
    '-hff': '--hf-file',
    '--hf-file': '--hf-file',
    '-a': '--alias',
    '--alias': '--alias',
    '-mm': '--mmproj',
    '--mmproj': '--mmproj',
    '-mmu': '--mmproj-url',
    '--mmproj-url': '--mmproj-url',
    '--mmproj-auto': '--mmproj-auto',
    '--no-mmproj': '--no-mmproj',
    '--no-mmproj-auto': '--no-mmproj-auto',
    '--models-dir': '--models-dir',
    '--models-preset': '--models-preset',
  };

  List<String> parse(String input) {
    if (input.contains('\x00')) {
      throw const ServerCustomArgsException(
        ServerCustomArgsError.nullCharacter,
      );
    }

    final arguments = <String>[];
    final current = StringBuffer();
    String? quote;
    var started = false;

    void finishArgument() {
      if (!started) return;
      arguments.add(current.toString());
      current.clear();
      started = false;
    }

    for (var i = 0; i < input.length; i++) {
      final character = input[i];
      if (character == r'\' && quote != "'") {
        if (i + 1 == input.length) {
          throw const ServerCustomArgsException(
            ServerCustomArgsError.trailingEscape,
          );
        }
        final next = input[i + 1];
        // Inside double quotes, ordinary backslashes stay literal.
        if (quote == '"' &&
            !['"', r'\', r'$', '`', '\n', '\r'].contains(next)) {
          current.write(character);
          continue;
        }
        i++;
        if (next == '\n' || next == '\r') {
          if (next == '\r' && i + 1 < input.length && input[i + 1] == '\n') {
            i++;
          }
          continue;
        }
        current.write(next);
        started = true;
      } else if (quote != null) {
        if (character == quote) {
          quote = null;
        } else {
          current.write(character);
        }
      } else if (character == "'" || character == '"') {
        quote = character;
        started = true;
      } else if (_whitespace.hasMatch(character)) {
        finishArgument();
      } else {
        current.write(character);
        started = true;
      }
    }

    if (quote != null) {
      throw const ServerCustomArgsException(
        ServerCustomArgsError.unclosedQuote,
      );
    }
    finishArgument();

    for (final argument in arguments) {
      // Also catch equals forms and underscore spellings before native parsing.
      var option = argument.split('=').first;
      if (option.startsWith('--')) option = option.replaceAll('_', '-');
      final protected = _protectedOptions[option];
      if (protected != null) {
        throw ServerCustomArgsException(
          ServerCustomArgsError.protectedArgument,
          argument: protected,
        );
      }
    }
    return arguments;
  }
}
