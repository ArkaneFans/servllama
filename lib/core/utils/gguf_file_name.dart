// Filename helpers for GGUF packages stored on disk or listed by a hub.

import 'package:servllama/core/errors/model_operation_exception.dart';

/// llama.cpp discovers siblings from the exact stem and 5-digit split suffix.
class GgufShard {
  const GgufShard._(this.stem, this.index, this.count);

  final String stem;
  final int index;
  final int count;

  static final _suffix = RegExp(
    r'^(.+)-(\d{5})-of-(\d{5})\.gguf$',
    caseSensitive: false,
  );

  static GgufShard? parse(String fileName) {
    final match = _suffix.firstMatch(_baseName(fileName));
    return match == null
        ? null
        : GgufShard._(match[1]!, int.parse(match[2]!), int.parse(match[3]!));
  }

  String fileNameFor(int number) {
    final part = number.toString().padLeft(5, '0');
    final total = count.toString().padLeft(5, '0');
    return '$stem-$part-of-$total.gguf';
  }

  /// Validate the entire selection before copying or moving any files.
  static List<T> ordered<T>(List<T> files, String Function(T) name) {
    const invalid = ModelOperationException(
      ModelOperationErrorCode.invalidGgufShards,
    );
    if (files.isEmpty) throw invalid;
    for (final file in files) {
      final fileName = name(file);
      if (!isGgufFileName(fileName) ||
          fileName != _baseName(fileName) ||
          isMmprojFileName(fileName)) {
        throw files.length > 1
            ? invalid
            : const ModelOperationException(
                ModelOperationErrorCode.unsupportedGgufFile,
              );
      }
    }
    final shard = parse(name(files.first));
    if (shard == null && files.length == 1) return files;
    if (shard == null || shard.count != files.length) throw invalid;
    final sorted = files.toList()..sort((a, b) => name(a).compareTo(name(b)));
    for (var i = 0; i < sorted.length; i++) {
      if (name(sorted[i]) != shard.fileNameFor(i + 1)) throw invalid;
    }
    return sorted;
  }
}

bool isGgufFileName(String fileName) {
  return _baseName(fileName).toLowerCase().endsWith('.gguf');
}

/// Projector files are identified by the substring `mmproj` in the base name,
/// not only a `mmproj-` prefix. Hub uploads often look like
/// `Qwen3.5-0.8B-mmproj-f16.gguf`.
bool isMmprojFileName(String fileName) {
  final normalized = _baseName(fileName).toLowerCase();
  return normalized.endsWith('.gguf') && normalized.contains('mmproj');
}

String _baseName(String fileName) {
  return fileName.split(RegExp(r'[\\/]')).last;
}
