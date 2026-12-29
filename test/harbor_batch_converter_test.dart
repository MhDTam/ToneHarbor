import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:toneharbor/features/desktop/harbor_audio_effects.dart';
import 'package:toneharbor/features/desktop/harbor_batch_converter.dart';
import 'package:toneharbor/features/desktop/harbor_media_engine.dart';

class _FakeMediaEngine extends HarborMediaEngine {
  final List<String> exportedInputs = [];
  final Set<String> failInputs;

  _FakeMediaEngine({this.failInputs = const {}});

  @override
  Future<double?> duration(String input) async => 10;

  @override
  Future<void> export({
    required String input,
    required String output,
    double start = 0,
    double? end,
    double volume = 1,
    double fadeIn = 0,
    double fadeOut = 0,
    bool spatial = false,
    double rotation = 0.125,
    double depth = 1,
    double reverb = .3,
    AudioEditEffects effects = const AudioEditEffects(),
    void Function(double seconds)? onProgress,
  }) async {
    exportedInputs.add(input);
    if (failInputs.contains(input)) {
      throw StateError('Simulated export failure for $input');
    }
    onProgress?.call(5);
    await File(output).writeAsString('converted:$input');
    onProgress?.call(10);
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('toneharbor_batch_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('skips completed jobs on retry after a failure and keeps output path',
      () async {
    final firstEngine = _FakeMediaEngine(failInputs: {'b.wav'});
    final converter = HarborBatchConverter(engine: firstEngine);

    final firstRun = await converter.convert(
      inputs: ['a.wav', 'b.wav'],
      outputDirectory: tempDir.path,
      format: 'mp3',
      onUpdate: (_) {},
    );
    expect(firstEngine.exportedInputs, ['a.wav', 'b.wav']);
    expect(firstRun[0].status, BatchJobStatus.completed);
    expect(firstRun[1].status, BatchJobStatus.failed);
    final originalAOutput = firstRun[0].output!;

    final retryEngine = _FakeMediaEngine();
    final retryConverter = HarborBatchConverter(engine: retryEngine);
    final secondRun = await retryConverter.convert(
      inputs: ['a.wav', 'b.wav'],
      outputDirectory: tempDir.path,
      format: 'mp3',
      existingJobs: firstRun,
      onUpdate: (_) {},
    );
    expect(retryEngine.exportedInputs, ['b.wav']);
    expect(secondRun[0].status, BatchJobStatus.completed);
    expect(secondRun[0].output, originalAOutput);
    expect(secondRun[1].status, BatchJobStatus.completed);
  });

  test('converts only newly added file when prior outputs still exist',
      () async {
    final firstEngine = _FakeMediaEngine();
    final converter = HarborBatchConverter(engine: firstEngine);

    final firstRun = await converter.convert(
      inputs: ['a.wav', 'b.wav'],
      outputDirectory: tempDir.path,
      format: 'mp3',
      onUpdate: (_) {},
    );
    expect(firstEngine.exportedInputs, ['a.wav', 'b.wav']);

    final secondEngine = _FakeMediaEngine();
    final secondConverter = HarborBatchConverter(engine: secondEngine);
    final secondRun = await secondConverter.convert(
      inputs: ['a.wav', 'b.wav', 'c.wav'],
      outputDirectory: tempDir.path,
      format: 'mp3',
      existingJobs: firstRun,
      onUpdate: (_) {},
    );
    expect(secondEngine.exportedInputs, ['c.wav']);
    expect(
        secondRun.every((j) => j.status == BatchJobStatus.completed), isTrue);
    expect(secondRun[0].output, firstRun[0].output);
    expect(secondRun[1].output, firstRun[1].output);
  });

  test('re-converts a completed job if its output file was deleted', () async {
    final firstEngine = _FakeMediaEngine();
    final converter = HarborBatchConverter(engine: firstEngine);

    final firstRun = await converter.convert(
      inputs: ['a.wav'],
      outputDirectory: tempDir.path,
      format: 'mp3',
      onUpdate: (_) {},
    );
    final outputFile = File(firstRun[0].output!);
    expect(await outputFile.exists(), isTrue);
    await outputFile.delete();

    final secondEngine = _FakeMediaEngine();
    final secondConverter = HarborBatchConverter(engine: secondEngine);
    final secondRun = await secondConverter.convert(
      inputs: ['a.wav'],
      outputDirectory: tempDir.path,
      format: 'mp3',
      existingJobs: firstRun,
      onUpdate: (_) {},
    );
    expect(secondEngine.exportedInputs, ['a.wav']);
    expect(secondRun[0].status, BatchJobStatus.completed);
  });

  test('re-converts all jobs when existingJobs is omitted (format/folder change)',
      () async {
    final firstEngine = _FakeMediaEngine();
    final converter = HarborBatchConverter(engine: firstEngine);
    await converter.convert(
      inputs: ['a.wav', 'b.wav'],
      outputDirectory: tempDir.path,
      format: 'mp3',
      onUpdate: (_) {},
    );

    final secondEngine = _FakeMediaEngine();
    final secondConverter = HarborBatchConverter(engine: secondEngine);
    await secondConverter.convert(
      inputs: ['a.wav', 'b.wav'],
      outputDirectory: tempDir.path,
      format: 'wav',
      onUpdate: (_) {},
    );
    expect(secondEngine.exportedInputs, ['a.wav', 'b.wav']);
  });
}
