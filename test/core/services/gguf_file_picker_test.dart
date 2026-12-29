import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/errors/model_operation_exception.dart';
import 'package:servllama/core/services/gguf_file_picker.dart';

void main() {
  group('GgufFilePicker', () {
    test('returns null when user cancels picking', () async {
      final picker = GgufFilePicker(pickFiles: () async => null);

      final result = await picker.pickSingle();

      expect(result, isNull);
    });

    test('returns selected file when gguf file is chosen', () async {
      final picker = GgufFilePicker(
        pickFiles: () async => FilePickerResult(<PlatformFile>[
          PlatformFile(
            name: 'model.gguf',
            path: 'C:\\models\\model.gguf',
            size: 1024,
          ),
        ]),
      );

      final result = await picker.pickSingle();

      expect(result, isNotNull);
      expect(result!.fileName, 'model.gguf');
      expect(result.path, 'C:\\models\\model.gguf');
    });

    GgufFilePicker selection(List<String> names) => GgufFilePicker(
      pickFiles: () async => FilePickerResult([
        for (final (i, name) in names.indexed)
          PlatformFile(name: name, path: '/cache/$i/$name', size: 3),
      ]),
    );

    const first = 'Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf';
    const second = 'Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf';

    test(
      'keeps picker cache paths and promotes the first GGUF shard',
      () async {
        final result = await selection([second, first]).pickSingle();
        expect(result!.path, '/cache/1/$first');
        expect(result.additionalShards.single.path, '/cache/0/$second');
      },
    );

    test('rejects incomplete, mixed or duplicate GGUF selections', () async {
      for (final names in [
        [first],
        [second],
        [first, first],
        [first, 'Qwen4-35B-A3B-UD-Q3_K_XL-00002-of-00002.gguf'],
        [first, 'mmproj-F16.gguf'],
        ['a.gguf', 'b.gguf'],
        [first, '../$second'],
        [first, 'Qwen4-35B-A3B-UD-Q4_K_XL-00000-of-00002.gguf'],
      ]) {
        await expectLater(
          selection(names).pickSingle(),
          throwsA(
            isA<ModelOperationException>().having(
              (error) => error.code,
              'code',
              ModelOperationErrorCode.invalidGgufShards,
            ),
          ),
        );
      }
    });

    test('rejects non-gguf files after picking', () async {
      final picker = GgufFilePicker(
        pickFiles: () async => FilePickerResult(<PlatformFile>[
          PlatformFile(
            name: 'notes.txt',
            path: 'C:\\models\\notes.txt',
            size: 12,
          ),
        ]),
      );

      expect(
        picker.pickSingle,
        throwsA(
          isA<ModelOperationException>().having(
            (error) => error.code,
            'code',
            ModelOperationErrorCode.unsupportedGgufFile,
          ),
        ),
      );
    });
  });
}
