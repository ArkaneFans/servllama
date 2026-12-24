import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/core/logging/app_logger.dart';
import 'package:servllama/core/services/llama_cpp_device_probe_service.dart';

void main() {
  test(
    'different environment overrides invalidate cached device metadata',
    () async {
      var calls = 0;
      final service = LlamaCppDeviceProbeService(
        runner: () async {
          calls++;
          return 'Available devices:\n  HTP0: Hexagon\n';
        },
      );
      final first = await service.probe(environment: {'MODE': 'one'});
      expect(await service.probe(environment: {'MODE': 'one'}), same(first));
      await service.probe(environment: {'MODE': 'two'});
      expect(calls, 2);
    },
  );
  test(
    'queries JNI registry, logs safe diagnostics and caches the result',
    () async {
      final logger = AppLogger();
      addTearDown(logger.dispose);
      const output = '''
JNI driver libraries:
  libOpenCL.so: loaded
  libcdsprpc.so: loaded
Available devices:
  GPUOpenCL: Adreno
  HTP0: Hexagon
''';
      var runs = 0;
      final service = LlamaCppDeviceProbeService(
        logger: logger,
        runner: () async {
          runs++;
          return output;
        },
      );
      final result = await service.probe();
      expect(result.openclDeviceName, 'GPUOpenCL');
      expect(result.hexagonDeviceName, 'HTP0');
      expect(result.rawOutput, output);
      expect(result.error, isNull);
      expect(
        logger.entriesFor(LogChannel.engine).single.message,
        'llama.cpp JNI device probe:\n$output'.trimRight(),
      );
      expect(await service.probe(), same(result));
      expect(runs, 1);
      await service.probe(force: true);
      expect(runs, 2);
    },
  );

  test(
    'missing JNI/vendor support returns CPU only without exporting exception paths',
    () async {
      final logger = AppLogger();
      addTearDown(logger.dispose);
      final service = LlamaCppDeviceProbeService(
        logger: logger,
        runner: () async => throw PlatformException(
          code: 'native_probe_failed',
          message: '/private/model/path secret',
        ),
      );
      final result = await service.probe();
      expect(result.error, 'native_probe_failed');
      expect(result.openclAvailable, isFalse);
      expect(result.hexagonAvailable, isFalse);
      expect(result.rawOutput, isEmpty);
      expect(
        logger.entriesFor(LogChannel.engine).single.message,
        isNot(contains('secret')),
      );
      expect(
        logger.entriesFor(LogChannel.engine).single.message,
        isNot(contains('/private')),
      );
    },
  );
}
