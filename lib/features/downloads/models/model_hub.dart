import 'package:servllama/core/errors/model_operation_exception.dart';
import 'package:servllama/core/models/inference_engine.dart';
import 'package:servllama/core/utils/gguf_file_name.dart';

/// Where a model can be fetched from. Both hubs expose the same three
/// capabilities the app needs: search, list repo files, download by path.
enum ModelHubSource {
  huggingFace,
  modelScope;

  static ModelHubSource fromStorageValue(String? value) {
    for (final source in ModelHubSource.values) {
      if (source.storageValue == value) {
        return source;
      }
    }
    return ModelHubSource.huggingFace;
  }

  String get storageValue {
    switch (this) {
      case ModelHubSource.huggingFace:
        return 'huggingface';
      case ModelHubSource.modelScope:
        return 'modelscope';
    }
  }

  Uri repositoryUri(String repoId) => Uri(
    scheme: 'https',
    host: this == ModelHubSource.huggingFace
        ? 'huggingface.co'
        : 'modelscope.cn',
    pathSegments: <String>[
      if (this == ModelHubSource.modelScope) 'models',
      ...repoId.split('/'),
    ],
  );

  /// Brand names, identical in every locale — deliberately not in the ARBs.
  String get displayName {
    switch (this) {
      case ModelHubSource.huggingFace:
        return 'Hugging Face';
      case ModelHubSource.modelScope:
        return '魔搭 ModelScope';
    }
  }
}

/// Model package layout requested from a hub search endpoint.
///
/// Search results carry this value explicitly. Repository names are not a
/// reliable signal: a regular Safetensors repository may contain neither
/// format, while some official MNN repositories do not have `mnn` in every
/// piece of metadata returned by a hub.
enum HubModelFormat {
  gguf,
  mnn;

  String get libraryTag => name;

  InferenceEngine get engine {
    switch (this) {
      case HubModelFormat.gguf:
        return InferenceEngine.llamaCpp;
      case HubModelFormat.mnn:
        return InferenceEngine.mnn;
    }
  }

  static HubModelFormat fromEngine(InferenceEngine engine) {
    switch (engine) {
      case InferenceEngine.llamaCpp:
        return HubModelFormat.gguf;
      case InferenceEngine.mnn:
        return HubModelFormat.mnn;
    }
  }
}

/// Server-side ranking for hub search.
///
/// English UI uses the same labels on both hubs. [trending] is Hugging Face
/// `trendingScore` and ModelScope `Default` (综合).
enum HubSearchSort { trending, downloads, likes }

/// A repository as it appears in search results.
class HubRepoSummary {
  const HubRepoSummary({
    required this.source,
    required this.format,
    required this.repoId,
    required this.owner,
    required this.name,
    this.downloads = 0,
    this.likes = 0,
    this.lastModified,
    this.fileCount,
    this.tags = const <String>[],
  });

  final ModelHubSource source;
  final HubModelFormat format;

  /// `owner/name`, the form both hubs use in their file and download APIs.
  final String repoId;
  final String owner;
  final String name;
  final int downloads;
  final int likes;
  final DateTime? lastModified;
  final int? fileCount;
  final List<String> tags;

  InferenceEngine get likelyEngine => format.engine;
}

/// One page returned by a model hub search endpoint.
///
/// [nextPageToken] is opaque to the provider: Hugging Face stores its cursor
/// here, while ModelScope stores the next page number. The originating client
/// is responsible for interpreting it on the next request.
class HubSearchPage {
  const HubSearchPage({required this.items, this.nextPageToken});

  final List<HubRepoSummary> items;
  final String? nextPageToken;

  bool get hasMore => nextPageToken != null;
}

/// One downloadable file inside a repository.
class HubRepoFile {
  const HubRepoFile({required this.path, required this.sizeBytes, this.sha256});

  final String path;
  final int sizeBytes;
  final String? sha256;

  String get fileName => path.split('/').last;

  bool get isGguf => fileName.toLowerCase().endsWith('.gguf');

  bool get isMnnModel => fileName.toLowerCase().endsWith('.mnn');

  bool get isMmproj => isMmprojFileName(fileName);

  // Repositories such as Unsloth Qwen4 bundle draft heads in MTP folders.
  bool get _inDraftFolder => path.toLowerCase().split('/').contains('mtp');

  /// Quantization tag parsed out of a GGUF filename (`Q4_K_M`, `IQ2_M`, …).
  /// Null for files that do not follow the convention.
  String? get quantLabel {
    final shard = GgufShard.parse(fileName);
    final match = RegExp(
      r'[.-]((?:I?Q\d+(?:_[A-Z0-9]+)*)|F16|F32|BF16)\.gguf$',
      caseSensitive: false,
    ).firstMatch(shard == null ? fileName : '${shard.stem}.gguf');
    return match?.group(1)?.toUpperCase();
  }
}

/// One selectable model. Preserve the original file sizes, paths and hashes
/// for each transfer, with the first shard as the llama.cpp entry point.
class HubGgufQuantization {
  HubGgufQuantization._(this.modelName, List<HubRepoFile> files)
    : files = List.unmodifiable(files);

  final String modelName;
  final List<HubRepoFile> files;
  String get path => files.first.path;
  String get label => files.length == 1 ? files.first.fileName : modelName;
  late final int sizeBytes = files.fold(
    0,
    (total, file) => total + file.sizeBytes,
  );
}

/// A repository plus its file listing.
class HubRepoDetail {
  const HubRepoDetail({
    required this.summary,
    required this.files,
    this.revision = 'main',
  });

  final HubRepoSummary summary;
  final List<HubRepoFile> files;
  final String revision;

  List<HubRepoFile> get ggufFiles => files
      .where((file) => file.isGguf && !file.isMmproj && !file._inDraftFolder)
      .toList(growable: false);

  List<HubGgufQuantization> get ggufQuantizations {
    final models = <HubGgufQuantization>[];
    final groups = <(String, String, int), List<HubRepoFile>>{};
    for (final file in ggufFiles) {
      final shard = GgufShard.parse(file.fileName);
      if (shard == null) {
        final name = file.fileName;
        models.add(
          HubGgufQuantization._(name.substring(0, name.length - 5), [file]),
        );
        continue;
      }
      final directory = file.path.substring(0, file.path.lastIndexOf('/') + 1);
      final key = (directory, shard.stem, shard.count);
      (groups[key] ??= []).add(file);
    }
    for (final entry in groups.entries) {
      try {
        final parts = GgufShard.ordered(entry.value, (file) => file.fileName);
        models.add(HubGgufQuantization._(entry.key.$2, parts));
      } on ModelOperationException {
        // One incomplete quantization should not hide other usable variants.
        continue;
      }
    }
    return models;
  }

  List<HubRepoFile> get mmprojFiles => files
      .where((file) => file.isMmproj && !file._inDraftFolder)
      .toList(growable: false);

  bool get hasMmproj => mmprojFiles.isNotEmpty;

  bool get hasMnnModelFiles => files.any((file) => file.isMnnModel);

  HubRepoFile? get mmprojFile => mmprojFiles.isEmpty ? null : mmprojFiles.first;
}
