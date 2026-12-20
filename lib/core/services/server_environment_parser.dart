class ServerEnvironmentException implements Exception {
  const ServerEnvironmentException(this.line);
  final int line;
  @override
  String toString() => 'Invalid server environment at line $line';
}

/// Literal NAME=value lines. Values are not shell-expanded or unquoted.
class ServerEnvironmentParser {
  const ServerEnvironmentParser();
  Map<String, String> parse(String input) {
    final values = <String, String>{};
    final namePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
    final lines = input.split(RegExp(r'\r?\n'));
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
      final separator = line.indexOf('=');
      if (separator < 1 || line.contains('\u0000')) {
        throw ServerEnvironmentException(index + 1);
      }
      final name = line.substring(0, separator).trim();
      if (!namePattern.hasMatch(name)) {
        throw ServerEnvironmentException(index + 1);
      }
      values[name] = line.substring(separator + 1);
    }
    return values;
  }
}
