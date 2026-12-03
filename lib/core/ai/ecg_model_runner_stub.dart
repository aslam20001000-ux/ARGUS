import 'dart:typed_data';

/// Web version: TensorFlow Lite is not available.
class EcgModelRunner {
  EcgModelRunner._();

  static Future<EcgModelRunner> load(
    String asset, {
    required int inputLength,
    required int outputLength,
  }) async => throw UnsupportedError(
    'The ECG AI runs on Android and iOS, not in the browser.',
  );

  Future<List<double>> run(Float32List input) =>
      throw UnsupportedError('Not available on this platform.');

  Future<void> close() async {}
}
