import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

/// Loads the model from the app's assets and runs it in a background isolate,
/// so the ECG trace and the UI never stutter.
class EcgModelRunner {
  final Interpreter _interpreter;
  final IsolateInterpreter _isolate;
  final int _outputLength;

  EcgModelRunner._(this._interpreter, this._isolate, this._outputLength);

  /// Throws if the model's input or output size does not match
  /// model_config.json (a model and config from different trainings).
  static Future<EcgModelRunner> load(
    String asset, {
    required int inputLength,
    required int outputLength,
  }) async {
    final interpreter = await Interpreter.fromAsset(asset);
    try {
      final inShape = interpreter.getInputTensor(0).shape;
      final outShape = interpreter.getOutputTensor(0).shape;
      final inSize = inShape.fold<int>(1, (a, b) => a * b);
      if (inSize != inputLength || outShape.last != outputLength) {
        throw StateError(
          'Model shape $inShape → $outShape does not match model_config.json '
          '($inputLength samples, $outputLength labels).',
        );
      }
      final isolate = await IsolateInterpreter.create(
        address: interpreter.address,
      );
      return EcgModelRunner._(interpreter, isolate, outputLength);
    } catch (_) {
      interpreter.close();
      rethrow;
    }
  }

  /// Class probabilities for one preprocessed window.
  Future<List<double>> run(Float32List input) async {
    final x = [
      [
        for (final v in input) [v],
      ],
    ];
    final out = [List<double>.filled(_outputLength, 0)];
    await _isolate.run(x, out);
    return out[0];
  }

  Future<void> close() async {
    await _isolate.close();
    _interpreter.close();
  }
}
