import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/features/downloads/models/model_hub.dart';
import 'package:servllama/features/downloads/pages/hub_repo_page.dart';

void main() {
  group('HubRepoFile.isMmproj', () {
    test('treats names that contain mmproj as projector files', () {
      expect(
        const HubRepoFile(
          path: 'Qwen3.5-0.8B-mmproj-f16.gguf',
          sizeBytes: 10,
        ).isMmproj,
        isTrue,
      );
      expect(
        const HubRepoFile(path: 'mmproj-f32.gguf', sizeBytes: 10).isMmproj,
        isTrue,
      );
      expect(
        const HubRepoFile(
          path: 'Qwen3.5-0.8B-Q4_K_M.gguf',
          sizeBytes: 10,
        ).isMmproj,
        isFalse,
      );
    });
  });

  group('HubRepoDetail', () {
    const q4 = HubRepoFile(path: 'Qwen-Q4_K_M.gguf', sizeBytes: 40);
    const q8 = HubRepoFile(path: 'Qwen-Q8_0.gguf', sizeBytes: 80);
    const firstMmproj = HubRepoFile(
      path: 'Qwen3.5-0.8B-mmproj-f16.gguf',
      sizeBytes: 12,
    );
    const secondMmproj = HubRepoFile(path: 'mmproj-f32.gguf', sizeBytes: 24);

    final detail = HubRepoDetail(
      summary: const HubRepoSummary(
        source: ModelHubSource.huggingFace,
        format: HubModelFormat.gguf,
        repoId: 'owner/qwen',
        owner: 'owner',
        name: 'qwen',
      ),
      files: const <HubRepoFile>[q8, firstMmproj, q4, secondMmproj],
    );

    test(
      'groups only complete splits within one directory and ignores draft heads',
      () {
        const first = HubRepoFile(
          path: 'A/Qwen4-Q4_K_XL-00001-of-00002.gguf',
          sizeBytes: 20,
        );
        const second = HubRepoFile(
          path: 'A/Qwen4-Q4_K_XL-00002-of-00002.gguf',
          sizeBytes: 12,
        );
        final repo = HubRepoDetail(
          summary: detail.summary,
          files: const [
            second,
            first,
            HubRepoFile(
              path: 'B/Qwen4-Q4_K_XL-00001-of-00002.gguf',
              sizeBytes: 20,
            ),
            HubRepoFile(
              path: 'C/Qwen4-Q4_K_XL-00002-of-00002.gguf',
              sizeBytes: 12,
            ),
            HubRepoFile(
              path: 'A/Qwen4-Q4_K_XL-00001-of-00003.gguf',
              sizeBytes: 10,
            ),
            HubRepoFile(
              path: 'A/Qwen4-Q5_K_M-00001-of-00002.gguf',
              sizeBytes: 20,
            ),
            HubRepoFile(
              path: 'A/Qwen4-Q6_K-00002-of-00002.gguf',
              sizeBytes: 15,
            ),
            HubRepoFile(path: 'A/mtp/mtp-Qwen4-Q4_K.gguf', sizeBytes: 4),
            HubRepoFile(path: 'MTP/mmproj-F16.gguf', sizeBytes: 2),
            HubRepoFile(path: 'MTP/mtp-Qwen4-Q4_K.gguf', sizeBytes: 4),
            HubRepoFile(path: 'MTP/dflash-Qwen4-Q4_K_M.gguf', sizeBytes: 5),
            firstMmproj,
            q4,
          ],
        );

        final models = repo.ggufQuantizations;
        expect(models, hasLength(2));
        expect(repo.mmprojFiles, [firstMmproj]);
        final split = models.singleWhere((model) => model.path == first.path);
        expect(split.modelName, 'Qwen4-Q4_K_XL');
        expect(split.files, [first, second]);
        expect(split.sizeBytes, 32);
        expect(split.files.first.quantLabel, 'Q4_K_XL');
        expect(models.singleWhere((model) => model.path == q4.path).files, [
          q4,
        ]);
      },
    );

    test(
      'lists projector files in repository order and keeps the first one',
      () {
        expect(detail.hasMmproj, isTrue);
        expect(detail.mmprojFiles, <HubRepoFile>[firstMmproj, secondMmproj]);
        expect(detail.mmprojFile, firstMmproj);
        expect(detail.ggufFiles, <HubRepoFile>[q8, q4]);
      },
    );
  });

  group('ggufDownloadFiles', () {
    const quant = HubRepoFile(path: 'Qwen-Q4_K_M.gguf', sizeBytes: 40);
    const mmproj = HubRepoFile(
      path: 'Qwen3.5-0.8B-mmproj-f16.gguf',
      sizeBytes: 12,
    );

    test('includes the selected projector when vision is enabled', () {
      expect(
        ggufDownloadFiles(
          quantFile: quant,
          visionEnabled: true,
          mmprojFile: mmproj,
        ),
        <HubRepoFile>[quant, mmproj],
      );
    });

    test('downloads only the quant when vision is off', () {
      expect(
        ggufDownloadFiles(
          quantFile: quant,
          visionEnabled: false,
          mmprojFile: mmproj,
        ),
        <HubRepoFile>[quant],
      );
    });

    test('downloads only the quant when no projector is selected', () {
      expect(
        ggufDownloadFiles(quantFile: quant, visionEnabled: true),
        <HubRepoFile>[quant],
      );
    });
  });
}
