import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:servllama/core/database/app_database.dart';
import 'package:servllama/core/repositories/gguf_model_store.dart';
import 'package:servllama/core/errors/model_operation_exception.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/core/models/model_descriptor.dart';
import 'package:servllama/core/services/gguf_file_picker.dart';
import 'package:servllama/core/services/model_storage_paths.dart';
import 'package:servllama/core/utils/gguf_file_name.dart';

class LocalModelRepository {
  LocalModelRepository({
    Directory? appSupportDirectory,
    ModelStoragePaths? storagePaths,
    AppDatabase? database,
    AppLogger? logger,
  }) : _storagePaths =
           storagePaths ??
           ModelStoragePaths(appSupportDirectory: appSupportDirectory),
       _database = database,
       _logger = logger ?? AppLogger.instance;

  static const String modelsFolderName = ModelStoragePaths.modelsFolderName;

  final ModelStoragePaths _storagePaths;
  final AppDatabase? _database;
  AppDatabase? get database => _database;
  final AppLogger _logger;

  Future<GgufModelStore> get _store async =>
      GgufModelStore(_database ?? await AppDatabase.shared());
  final Random _random = Random();

  // Providers own separate repository instances, but share the SQLite database.
  // Serialize projector updates so concurrent downloads cannot lose entries.
  static Future<void> _projectorOperations = Future<void>.value();

  Future<T> _withProjectorLock<T>(Future<T> Function() operation) {
    final result = _projectorOperations.then((_) => operation());
    _projectorOperations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<List<ModelDescriptor>> listModels() => _withProjectorLock(_listModels);

  Future<List<ModelDescriptor>> _listModels() async {
    final store = await _store;
    final descriptors = await store.list();
    descriptors.sort((a, b) => b.importedAt.compareTo(a.importedAt));
    return descriptors;
  }

  Future<List<PickedGgufFile>> _validateFiles(
    List<PickedGgufFile> files,
  ) async {
    final ordered = GgufShard.ordered(files, (file) => file.fileName);
    final seen = <String>{};
    for (final file in ordered) {
      final stat = await File(file.path).stat();
      if (stat.type != FileSystemEntityType.file) {
        throw const ModelOperationException(
          ModelOperationErrorCode.selectedModelFileMissing,
        );
      }
      if (!seen.add(file.path) || (files.length > 1 && stat.size == 0)) {
        throw const ModelOperationException(
          ModelOperationErrorCode.invalidGgufShards,
        );
      }
    }
    return ordered;
  }

  Future<ModelDescriptor> importModel(
    PickedGgufFile pickedFile, {
    String? modelName,
  }) async {
    final files = await _validateFiles([
      pickedFile,
      ...pickedFile.additionalShards,
    ]);
    final resolvedModelName =
        modelName?.trim() ?? modelNameFromFileName(files.first.fileName);
    if (resolvedModelName.isEmpty) {
      throw const ModelOperationException(
        ModelOperationErrorCode.invalidModelName,
      );
    }
    _validateModelName(resolvedModelName);

    final models = await listModels();
    final normalizedModelName = _normalizeModelKey(resolvedModelName);
    final hasDuplicate = models.any(
      (model) => _normalizeModelKey(model.modelName) == normalizedModelName,
    );
    if (hasDuplicate) {
      throw const ModelOperationException(
        ModelOperationErrorCode.duplicateModelName,
      );
    }

    final modelDirectory = await _storagePaths.getModelDirectory(
      resolvedModelName,
    );
    if (await modelDirectory.exists()) {
      throw const ModelOperationException(
        ModelOperationErrorCode.duplicateModelName,
      );
    }
    await modelDirectory.create(recursive: true);

    try {
      var fileSize = 0;
      for (final file in files) {
        final target = _joinPath(modelDirectory.path, file.fileName);
        final copy = await File(file.path).copy(target);
        fileSize += await copy.length();
      }
      final descriptor = ModelDescriptor(
        id: _generateModelId(),
        modelName: resolvedModelName,
        sizeBytes: fileSize,
        storedDirectoryPath: modelDirectory.path,
        storedFilePath: _joinPath(modelDirectory.path, files.first.fileName),
        importedAt: DateTime.now(),
      );
      final store = await _store;
      await store.save(descriptor);
      return descriptor;
    } catch (_) {
      await _cleanupDirectory(modelDirectory.path);
      rethrow;
    }
  }

  Future<ModelDescriptor> addExternalModel(
    PickedGgufFile pickedFile, {
    required String modelName,
    int sizeBytes = 0,
  }) async {
    // Unlike SAF copies, these are real paths. A selection of any part
    // identifies the same model, rooted at the first file for llama.cpp.
    var path = pickedFile.path;
    final shard = GgufShard.parse(path);
    if (shard != null) {
      const invalid = ModelOperationException(
        ModelOperationErrorCode.invalidGgufShards,
      );
      if (shard.index < 1 ||
          shard.index > shard.count ||
          isMmprojFileName(path) ||
          p.basename(path) != shard.fileNameFor(shard.index)) {
        throw invalid;
      }
      final parent = p.dirname(path);
      path = p.join(parent, shard.fileNameFor(1));
      sizeBytes = 0;
      for (var i = 1; i <= shard.count; i++) {
        final file = File(p.join(parent, shard.fileNameFor(i)));
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file || stat.size <= 0) {
          throw invalid;
        }
        sizeBytes += stat.size;
      }
    }
    final store = await _store;
    for (final model in await store.list()) {
      if (model.storedFilePath == path) return model;
    }
    final descriptor = ModelDescriptor(
      id: _generateModelId(),
      modelName: modelName,
      sizeBytes: sizeBytes,
      storedDirectoryPath: File(path).parent.path,
      storedFilePath: path,
      importedAt: DateTime.now(),
      isExternal: true,
    );
    await store.save(descriptor);
    return descriptor;
  }

  Future<ModelDescriptor> importMmproj(
    String modelId,
    PickedGgufFile pickedFile,
  ) => _withProjectorLock(() async {
    final store = await _store;
    final descriptor = await store.find(modelId);
    if (descriptor == null) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelNotFound,
      );
    }

    final sourceFile = File(pickedFile.path);
    if (descriptor.isExternal) {
      if (!_isMmprojFileName(pickedFile.fileName)) {
        throw const ModelOperationException(
          ModelOperationErrorCode.unsupportedMmprojFile,
        );
      }
      if (_sameFilePath(sourceFile.path, descriptor.storedFilePath)) {
        throw const ModelOperationException(
          ModelOperationErrorCode.mmprojSameAsModelFile,
        );
      }
      final updated = descriptor.copyWith(
        mmprojFilePath: sourceFile.path,
        visionEnabled: true,
      );
      await store.save(updated);
      return updated;
    }
    if (!await sourceFile.exists()) {
      throw const ModelOperationException(
        ModelOperationErrorCode.selectedMmprojFileMissing,
      );
    }
    if (!_isMmprojFileName(pickedFile.fileName)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.unsupportedMmprojFile,
      );
    }

    final mmprojDestPath = _joinPath(
      descriptor.storedDirectoryPath,
      pickedFile.fileName,
    );
    if (_sameFilePath(mmprojDestPath, descriptor.storedFilePath)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.mmprojSameAsModelFile,
      );
    }

    final copiedFile = _sameFilePath(sourceFile.path, mmprojDestPath)
        ? sourceFile
        : await sourceFile.copy(mmprojDestPath);
    final updated = descriptor.copyWith(
      mmprojFilePath: copiedFile.path,
      visionEnabled: true,
    );
    await store.save(updated);
    final previous = descriptor.mmprojFilePath;
    if (previous != null &&
        !descriptor.mmprojFiles.containsValue(previous) &&
        !_sameFilePath(previous, copiedFile.path) &&
        await File(previous).exists()) {
      await File(previous).delete();
    }
    return updated;
  });

  Future<ModelDescriptor> removeMmproj(String modelId) async {
    final store = await _store;
    final descriptor = await store.find(modelId);
    if (descriptor == null) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelNotFound,
      );
    }

    final selected = descriptor.mmprojFilePath;
    if (selected == null) {
      return descriptor;
    }
    return removeMmprojFile(modelId, selected);
  }

  Future<ModelDescriptor> setVisionEnabled(String modelId, bool enabled) =>
      _withProjectorLock(() async {
        final store = await _store;
        final descriptor = await _requireModel(store, modelId);
        final updated = descriptor.copyWith(visionEnabled: enabled);
        await store.save(updated);
        return updated;
      });

  Future<ModelDescriptor> selectMmproj(String modelId, String filePath) =>
      _withProjectorLock(() async {
        final store = await _store;
        final descriptor = await _requireModel(store, modelId);
        if (!descriptor.availableMmprojs.containsValue(filePath) ||
            (!descriptor.isExternal && !await File(filePath).exists())) {
          throw const ModelOperationException(
            ModelOperationErrorCode.selectedMmprojFileMissing,
          );
        }
        final updated = descriptor.copyWith(mmprojFilePath: filePath);
        await store.save(updated);
        return updated;
      });

  Future<ModelDescriptor> removeMmprojFile(String modelId, String filePath) =>
      _withProjectorLock(() async {
        final store = await _store;
        final descriptor = await _requireModel(store, modelId);
        final files = Map<String, String>.from(descriptor.availableMmprojs);
        if (!files.containsValue(filePath)) {
          throw const ModelOperationException(
            ModelOperationErrorCode.selectedMmprojFileMissing,
          );
        }
        final file = File(filePath);
        if (!descriptor.isExternal && await file.exists()) {
          await file.delete();
        }
        files.removeWhere((_, path) => path == filePath);
        final selected = files.containsValue(descriptor.mmprojFilePath)
            ? descriptor.mmprojFilePath
            : (files.isEmpty ? null : files.values.first);
        final updated = descriptor.copyWith(
          mmprojFilePath: selected,
          mmprojFiles: files,
          visionEnabled: files.isNotEmpty && descriptor.isVisionEnabled,
        );
        await store.save(updated);
        return updated;
      });

  Future<ModelDescriptor> _requireModel(
    GgufModelStore store,
    String modelId,
  ) async {
    final model = await store.find(modelId);
    if (model == null) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelNotFound,
      );
    }
    return model;
  }

  Future<ModelDescriptor> renameModel(
    String modelId,
    String newName,
  ) => _withProjectorLock(() async {
    final store = await _store;
    final descriptor = await store.find(modelId);
    if (descriptor == null) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelNotFound,
      );
    }

    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      throw const ModelOperationException(
        ModelOperationErrorCode.emptyModelName,
      );
    }
    _validateModelName(trimmed);

    final allModels = await _listModels();
    final hasDuplicate = allModels.any(
      (m) =>
          m.id != modelId &&
          _normalizeModelKey(m.modelName) == _normalizeModelKey(trimmed),
    );
    if (hasDuplicate) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelNameExists,
      );
    }

    if (descriptor.isExternal) {
      final updated = descriptor.copyWith(modelName: trimmed);
      await store.save(updated);
      return updated;
    }

    final oldDir = Directory(descriptor.storedDirectoryPath);
    final newDir = await _storagePaths.getModelDirectory(trimmed);
    if (await newDir.exists()) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelDirectoryExists,
      );
    }
    final didRenameDirectory = await oldDir.exists();
    if (didRenameDirectory) {
      await oldDir.rename(newDir.path);
    }

    final oldFileName = descriptor.storedFilePath
        .split(Platform.pathSeparator)
        .last;
    final newStoredFilePath = _joinPath(newDir.path, oldFileName);
    String relocatedPath(String path) =>
        '${newDir.path}${path.substring(oldDir.path.length)}';

    final updated = descriptor.copyWith(
      modelName: trimmed,
      storedDirectoryPath: newDir.path,
      storedFilePath: newStoredFilePath,
      mmprojFilePath: descriptor.mmprojFilePath == null
          ? null
          : relocatedPath(descriptor.mmprojFilePath!),
      mmprojFiles: descriptor.mmprojFiles.map(
        (remotePath, localPath) =>
            MapEntry(remotePath, relocatedPath(localPath)),
      ),
    );
    try {
      await store.save(updated);
    } catch (_) {
      // Keep the original SQL path usable when committing the rename fails.
      if (didRenameDirectory) {
        await Directory(newDir.path).rename(oldDir.path);
      }
      rethrow;
    }
    return updated;
  });

  /// Registers downloaded GGUF files by *moving* them into the models
  /// directory. Import copies, which would mean writing a second multi-GB copy
  /// of a file the app just wrote itself; downloads land in private storage on
  /// the same volume, so a rename is both correct and free.
  Future<ModelDescriptor> adoptDownloadedModel({
    required String modelName,
    required File modelFile,
    List<File> additionalShards = const [],
    File? mmprojFile,
    String? mmprojRemotePath,
    String? sourceValue,
    String? repoId,
    String? revision,
  }) async {
    final trimmedName = modelName.trim();
    if (trimmedName.isEmpty) {
      throw const ModelOperationException(
        ModelOperationErrorCode.emptyModelName,
      );
    }
    _validateModelName(trimmedName);

    final files = await _validateFiles([
      for (final file in [modelFile, ...additionalShards])
        PickedGgufFile(path: file.path, fileName: _fileName(file.path)),
    ]);
    if (mmprojFile != null && !isMmprojFileName(mmprojFile.path)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.unsupportedMmprojFile,
      );
    }

    final models = await listModels();
    final normalized = _normalizeModelKey(trimmedName);
    if (models.any((m) => _normalizeModelKey(m.modelName) == normalized)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.duplicateModelName,
      );
    }

    final modelDirectory = await _storagePaths.getModelDirectory(trimmedName);
    if (await modelDirectory.exists()) {
      throw const ModelOperationException(
        ModelOperationErrorCode.duplicateModelName,
      );
    }
    await modelDirectory.create(recursive: true);

    final moved = <File, File>{};
    Future<File> move(File source) async {
      final destination = await _moveInto(
        source,
        modelDirectory.path,
        _fileName(source.path),
      );
      moved[source] = destination;
      return destination;
    }

    try {
      var fileSize = 0;
      for (final file in files) {
        final stored = await move(File(file.path));
        fileSize += await stored.length();
      }
      String? storedMmprojPath;
      if (mmprojFile != null && await mmprojFile.exists()) {
        storedMmprojPath = (await move(mmprojFile)).path;
      }

      final descriptor = ModelDescriptor(
        id: _generateModelId(),
        modelName: trimmedName,
        sizeBytes: fileSize,
        storedDirectoryPath: modelDirectory.path,
        storedFilePath: _joinPath(modelDirectory.path, files.first.fileName),
        importedAt: DateTime.now(),
        mmprojFilePath: storedMmprojPath,
        mmprojFiles: <String, String>{
          if (storedMmprojPath != null)
            mmprojRemotePath ?? _fileName(storedMmprojPath): storedMmprojPath,
        },
        sourceValue: sourceValue,
        repoId: repoId,
        revision: revision,
      );
      final store = await _store;
      await store.save(descriptor);
      _logger.info('已收录下载的模型: $trimmedName', channel: LogChannel.model);
      return descriptor;
    } catch (_) {
      // Keep staged downloads retryable after a failed move or DB commit.
      // Never overwrite a concurrently restored source during rollback.
      for (final entry in moved.entries) {
        if (await entry.key.exists()) rethrow;
        await _moveInto(
          entry.value,
          entry.key.parent.path,
          _fileName(entry.key.path),
        );
      }
      await _cleanupDirectory(modelDirectory.path);
      rethrow;
    }
  }

  /// Adds and selects a downloaded projector without deleting other versions.
  /// An explicit vision-off preference is preserved if changed during download.
  Future<ModelDescriptor> adoptDownloadedMmproj({
    required String modelId,
    required File mmprojFile,
    String? remotePath,
  }) => _withProjectorLock(() async {
    final store = await _store;
    final descriptor = await store.find(modelId);
    if (descriptor == null) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelNotFound,
      );
    }

    if (!await mmprojFile.exists()) {
      throw const ModelOperationException(
        ModelOperationErrorCode.selectedMmprojFileMissing,
      );
    }

    final mmprojName = _fileName(mmprojFile.path);
    if (!_isMmprojFileName(mmprojName)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.unsupportedMmprojFile,
      );
    }

    final key = remotePath ?? mmprojName;
    final segments = key.split(RegExp(r'[\\/]'));
    if (segments.any(
      (part) =>
          part.isEmpty ||
          part == '.' ||
          part == '..' ||
          RegExp(r'[:\x00-\x1F]').hasMatch(part),
    )) {
      throw const ModelOperationException(
        ModelOperationErrorCode.unsupportedMmprojFile,
      );
    }
    final files = Map<String, String>.from(descriptor.availableMmprojs);
    final mmprojDestPath =
        files[key] ??
        _joinPath(
          _joinPath(descriptor.storedDirectoryPath, 'projectors'),
          segments.join(Platform.pathSeparator),
        );
    if (_sameFilePath(mmprojDestPath, descriptor.storedFilePath)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.mmprojSameAsModelFile,
      );
    }

    final destinationFile = File(mmprojDestPath);
    await destinationFile.parent.create(recursive: true);
    final stored = _sameFilePath(mmprojFile.path, mmprojDestPath)
        ? mmprojFile
        : await _moveInto(
            mmprojFile,
            destinationFile.parent.path,
            _fileName(mmprojDestPath),
          );
    files[key] = stored.path;
    final updated = descriptor.copyWith(
      mmprojFilePath: stored.path,
      mmprojFiles: files,
    );
    await store.save(updated);
    return updated;
  });

  Future<bool> isModelDirectoryOccupied(
    String modelName, {
    String? excludingModelId,
  }) async {
    ModelDescriptor? excluded;
    if (excludingModelId != null) {
      for (final model in await listModels()) {
        if (model.id == excludingModelId) {
          excluded = model;
          break;
        }
      }
    }
    final directory = await _storagePaths.getModelDirectory(modelName);
    if (await directory.exists() &&
        !_sameDirectoryPath(directory.path, excluded?.storedDirectoryPath)) {
      return true;
    }
    final parent = directory.parent;
    if (!await parent.exists()) {
      return false;
    }
    final normalized = _normalizeModelKey(modelName.trim());
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is Directory &&
          !_sameDirectoryPath(entity.path, excluded?.storedDirectoryPath) &&
          _normalizeModelKey(_fileName(entity.path)) == normalized) {
        return true;
      }
    }
    return false;
  }

  /// Rename first; falls back to copy+delete when the source sits on another
  /// volume (rename fails with EXDEV there).
  Future<File> _moveInto(
    File source,
    String directoryPath,
    String fileName,
  ) async {
    final targetPath = _joinPath(directoryPath, fileName);
    try {
      return await source.rename(targetPath);
    } on FileSystemException {
      final copied = await source.copy(targetPath);
      await source.delete();
      return copied;
    }
  }

  Future<void> deleteModel(String modelId) async {
    final store = await _store;
    final descriptor = await store.find(modelId);
    if (descriptor == null) {
      throw const ModelOperationException(
        ModelOperationErrorCode.modelNotFoundOrDeleted,
      );
    }

    if (!descriptor.isExternal) {
      await _cleanupDirectory(descriptor.storedDirectoryPath);
    }
    await store.remove(modelId);
  }

  Future<void> _cleanupDirectory(String directoryPath) async {
    final directory = Directory(directoryPath);
    if (!await directory.exists()) {
      return;
    }
    final root = await _storagePaths.getModelsDirectory();
    final resolved = p.normalize(await directory.resolveSymbolicLinks());
    final expected = p.join(
      await root.resolveSymbolicLinks(),
      p.basename(directory.path),
    );
    if (!p.equals(resolved, expected)) {
      throw StateError('Unexpected model storage path');
    }
    await directory.delete(recursive: true);
  }

  String _generateModelId() {
    return 'model_${DateTime.now().microsecondsSinceEpoch}_${_random.nextInt(1 << 32)}';
  }

  static String modelNameFromFileName(String sourceValue) {
    final trimmed = sourceValue.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final shard = GgufShard.parse(trimmed);
    if (shard != null) return shard.stem.trim();
    const suffix = '.gguf';
    if (trimmed.toLowerCase().endsWith(suffix)) {
      return trimmed.substring(0, trimmed.length - suffix.length).trim();
    }
    return trimmed;
  }

  String _normalizeModelKey(String modelName) => modelName.toLowerCase();

  String _fileName(String path) => path.split(RegExp(r'[\\/]')).last;

  bool _sameDirectoryPath(String path, String? other) =>
      other != null && _normalizeFilePath(path) == _normalizeFilePath(other);

  // Model names become directory names under models/; anything that could
  // escape that directory or is invalid as a single path segment is rejected.
  static final RegExp _invalidModelNameChars = RegExp(r'[\\/\x00-\x1F]');

  void _validateModelName(String modelName) {
    if (modelName == '.' ||
        modelName == '..' ||
        _invalidModelNameChars.hasMatch(modelName)) {
      throw const ModelOperationException(
        ModelOperationErrorCode.invalidModelName,
      );
    }
  }

  bool _isMmprojFileName(String fileName) => isMmprojFileName(fileName);

  bool _sameFilePath(String left, String right) {
    final normalizedLeft = _normalizeFilePath(left);
    final normalizedRight = _normalizeFilePath(right);
    return normalizedLeft == normalizedRight;
  }

  String _normalizeFilePath(String path) {
    final normalized = path
        .replaceAll('/', Platform.pathSeparator)
        .replaceAll('\\', Platform.pathSeparator);
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  String _joinPath(String left, String right) {
    final needsSeparator =
        !left.endsWith(Platform.pathSeparator) &&
        !right.startsWith(Platform.pathSeparator);
    if (needsSeparator) {
      return '$left${Platform.pathSeparator}$right';
    }
    return '$left$right';
  }
}
