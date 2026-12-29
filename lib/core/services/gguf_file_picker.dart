import 'package:file_picker/file_picker.dart';
import 'package:servllama/core/errors/model_operation_exception.dart';
import 'package:servllama/core/utils/gguf_file_name.dart';

class PickedGgufFile {
  const PickedGgufFile({
    required this.path,
    required this.fileName,
    this.additionalShards = const [],
  });

  final String path;
  final String fileName;
  final List<PickedGgufFile> additionalShards;
}

class GgufFilePicker {
  GgufFilePicker({Future<FilePickerResult?> Function()? pickFiles})
    : _pickFiles = pickFiles;

  final Future<FilePickerResult?> Function()? _pickFiles;

  /// Select one logical model. Android may cache each part in a separate
  /// directory, so keep every picker-provided path instead of guessing siblings.
  Future<PickedGgufFile?> pickSingle() => _pickGguf(model: true);

  Future<PickedGgufFile?> pickSingleMmproj() => _pickGguf(model: false);

  Future<PickedGgufFile?> _pickGguf({required bool model}) async {
    final result =
        await (_pickFiles?.call() ??
            FilePicker.platform.pickFiles(
              type: FileType.any,
              allowMultiple: model,
            ));

    if (result == null || result.files.isEmpty) {
      return null;
    }

    final files = model
        ? GgufShard.ordered(result.files, (file) => file.name)
        : result.files;
    final picked = files.map(_fromPlatformFile).toList();
    if (picked.length == 1) return picked.single;
    return PickedGgufFile(
      path: picked.first.path,
      fileName: picked.first.fileName,
      additionalShards: picked.sublist(1),
    );
  }

  PickedGgufFile _fromPlatformFile(PlatformFile file) {
    if (!isGgufFileName(file.name)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.unsupportedGgufFile,
      );
    }

    final filePath = file.path;
    if (filePath == null || filePath.isEmpty) {
      throw const ModelOperationException(
        ModelOperationErrorCode.selectedFilePathUnavailable,
      );
    }

    return PickedGgufFile(path: filePath, fileName: file.name);
  }
}
