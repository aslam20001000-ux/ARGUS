import 'dart:convert';
import 'dart:io';

import 'package:argus/core/ai/ecg_preprocessing.dart';
import 'package:flutter_test/flutter_test.dart';

/// Checks that the Dart preprocessing gives the same numbers as the
/// "Preprocessing" cell of ml/argus_ecg_training.ipynb, using the test vector
/// the notebook writes (copy it to test/fixtures/ after each training).
void main() {
  final file = File('test/fixtures/ecg_preprocess_vector.json');
  final vector = file.existsSync()
      ? jsonDecode(file.readAsStringSync()) as Map<String, dynamic>
      : null;
  final skip = vector == null ? 'No test vector in test/fixtures/' : null;

  List<double> list(String key) => [
    for (final v in vector![key] as List) (v as num).toDouble(),
  ];

  void expectClose(List<double> actual, List<double> expected, double tol) {
    expect(actual.length, expected.length);
    var worst = 0.0;
    for (var i = 0; i < actual.length; i++) {
      final d = (actual[i] - expected[i]).abs();
      if (d > worst) worst = d;
    }
    expect(worst, lessThan(tol), reason: 'max difference $worst');
  }

  test('resampling matches numpy', () {
    final config = EcgModelConfig.fromJson(vector!['config']);
    final out = EcgPreprocessor.resampleLinear(
      list('raw'),
      (vector['source_fs'] as num).toInt(),
      config.sampleRateHz,
    );
    expectClose(out, list('resampled'), 1e-9);
  }, skip: skip);

  test('full pipeline matches the notebook', () {
    final config = EcgModelConfig.fromJson(vector!['config']);
    final input = EcgPreprocessor.prepare(
      list('raw'),
      (vector['source_fs'] as num).toInt(),
      config,
    );
    expect(input, isNotNull);
    // The model input is float32.
    expectClose(input!.toList(), list('processed'), 1e-5);
  }, skip: skip);

  test('not enough samples gives no window', () {
    const config = EcgModelConfig(
      modelFile: 'm.tflite',
      labels: ['a'],
      sampleRateHz: 250,
      windowSamples: 2000,
      filterSos: [
        [1, 0, 0, 1, 0, 0],
      ],
      zscoreEps: 1e-6,
      clip: 10,
      runEvery: Duration(seconds: 4),
      minConfidence: 0.6,
    );
    expect(
      EcgPreprocessor.prepare(List.filled(1999, 1.0), 250, config),
      isNull,
    );
    final x = EcgPreprocessor.prepare(
      [for (var i = 0; i < 2500; i++) (i % 50).toDouble()],
      250,
      config,
    );
    expect(x!.length, 2000);
  });
}
