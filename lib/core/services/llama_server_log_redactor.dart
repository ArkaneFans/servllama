import 'dart:convert';

import 'package:servllama/core/security/log_redactor.dart';

/// Masks private launch values if llama-server includes them in its output.
/// Each process keeps its own values, including while an old stream drains.
class LlamaServerLogRedactor {
  LlamaServerLogRedactor(List<String> arguments)
    : _privateValues = _collectPrivateValues(arguments);

  final List<String> _privateValues;

  static final _privateOption = RegExp(
    r'(^|-)(key|token|secret|password|authorization)(-|$)|-(file|path|dir|url)$',
  );
  static const _privateOptions = {
    '-m',
    '--model',
    '-mm',
    '--mmproj',
    '-mu',
    '-mmu',
    '-hft',
    '--chat-template',
    '--grammar',
    '-j',
    '--json-schema',
    '--lora',
    '--lora-scaled',
    '-md',
    '--model-draft',
    '--spec-draft-model',
  };

  String redact(String message) {
    var result = message;
    for (final value in _privateValues) {
      result = result.replaceAll(value, '[REDACTED]');
    }
    return LogRedactor.redact(result);
  }

  static List<String> _collectPrivateValues(List<String> arguments) {
    final values = <String>{};
    String? privateValueFor;
    bool isPath(String value) => value.contains('/') || value.contains(r'\');
    void addPrivateValue(String value, {bool apiKeys = false}) {
      if (value.isEmpty) return;
      values.add(value);
      values.addAll(
        const LineSplitter().convert(value).where((line) => line.isNotEmpty),
      );
      if (apiKeys) {
        values.addAll(
          value
              .split(',')
              .map((key) => key.trim())
              .where((key) => key.isNotEmpty),
        );
      }
    }

    for (final argument in arguments) {
      if (privateValueFor != null) {
        addPrivateValue(argument, apiKeys: privateValueFor == '--api-key');
        privateValueFor = null;
        continue;
      }
      if (argument.startsWith('-')) {
        final equals = argument.indexOf('=');
        final option = (equals < 0 ? argument : argument.substring(0, equals))
            .replaceAll('_', '-')
            .toLowerCase();
        privateValueFor =
            _privateOptions.contains(option) || _privateOption.hasMatch(option)
            ? option
            : null;
        if (equals >= 0) {
          final value = argument.substring(equals + 1);
          if (value.isNotEmpty && (privateValueFor != null || isPath(value))) {
            addPrivateValue(value, apiKeys: option == '--api-key');
          }
          privateValueFor = null;
        }
      } else if (isPath(argument)) {
        addPrivateValue(argument);
      }
    }
    return values.toList()..sort((a, b) => b.length.compareTo(a.length));
  }
}
