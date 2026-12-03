import 'dart:math' as math;
import 'dart:typed_data';

/// Settings of the ECG model, read from `assets/models/model_config.json`
/// (written by `ml/argus_ecg_training.ipynb`).
class EcgModelConfig {
  final String modelFile;
  final List<String> labels;
  final int sampleRateHz;
  final int windowSamples;

  /// Second-order sections `[b0, b1, b2, a0, a1, a2]` of the band-pass filter.
  final List<List<double>> filterSos;
  final double zscoreEps;
  final double clip;
  final Duration runEvery;
  final double minConfidence;

  /// True when the notebook ran with QUICK_TEST (the model is not usable).
  final bool quickTest;
  final String dataset;
  final Map<String, dynamic> metrics;

  const EcgModelConfig({
    required this.modelFile,
    required this.labels,
    required this.sampleRateHz,
    required this.windowSamples,
    required this.filterSos,
    required this.zscoreEps,
    required this.clip,
    required this.runEvery,
    required this.minConfidence,
    this.quickTest = false,
    this.dataset = '',
    this.metrics = const {},
  });

  double get windowSeconds => windowSamples / sampleRateHz;

  factory EcgModelConfig.fromJson(Map<String, dynamic> j) {
    final pre = j['preprocessing'] as Map<String, dynamic>;
    final sos = [
      for (final row in pre['filter_sos'] as List)
        [for (final v in row as List) (v as num).toDouble()],
    ];
    if (sos.any((r) => r.length != 6 || r[3] != 1.0)) {
      throw const FormatException('filter_sos rows must be [b0,b1,b2,1,a1,a2]');
    }
    final config = EcgModelConfig(
      modelFile: j['model_file'] as String,
      labels: [for (final l in j['labels'] as List) l as String],
      sampleRateHz: (j['sample_rate_hz'] as num).toInt(),
      windowSamples: (j['window_samples'] as num).toInt(),
      filterSos: sos,
      zscoreEps: (pre['zscore_eps'] as num).toDouble(),
      clip: (pre['clip'] as num).toDouble(),
      runEvery: Duration(
        milliseconds: (((j['run_every_seconds'] as num?) ?? 4) * 1000).round(),
      ),
      minConfidence: ((j['min_confidence'] as num?) ?? 0.6).toDouble(),
      quickTest: j['quick_test'] == true,
      dataset: (j['dataset'] as String?) ?? '',
      metrics: (j['metrics'] as Map<String, dynamic>?) ?? const {},
    );
    if (config.labels.isEmpty || config.windowSamples <= 0) {
      throw const FormatException('model_config.json: no labels or window');
    }
    return config;
  }
}

/// Prepares raw ECG for the model.
///
/// This must do exactly what the "Preprocessing" cell of
/// `ml/argus_ecg_training.ipynb` does, in the same order. A difference does
/// not raise an error, the model just gives wrong answers. If you change one,
/// change the other; `test/ecg_preprocessing_test.dart` checks they match.
class EcgPreprocessor {
  EcgPreprocessor._();

  /// Linear interpolation from [fsIn] to [fsOut] (same as numpy `np.interp`
  /// on the grid `k * fsIn / fsOut`).
  static List<double> resampleLinear(List<double> x, int fsIn, int fsOut) {
    if (fsIn == fsOut || x.length < 2) return List<double>.of(x);
    final nOut = ((x.length - 1) * fsOut / fsIn).floor() + 1;
    final step = fsIn / fsOut;
    final out = List<double>.filled(nOut, 0);
    final last = x.length - 1;
    for (var k = 0; k < nOut; k++) {
      final t = k * step;
      var j = t.floor();
      if (j >= last) {
        out[k] = x[last];
        continue;
      }
      if (j < 0) j = 0;
      final slope = (x[j + 1] - x[j]) / ((j + 1) - j);
      out[k] = slope * (t - j) + x[j];
    }
    return out;
  }

  /// Forward-only IIR filter in second-order sections with a zero initial
  /// state (scipy `sosfilt`, transposed direct form II).
  static List<double> sosfilt(List<List<double>> sos, List<double> x) {
    var y = List<double>.of(x);
    for (final s in sos) {
      final b0 = s[0], b1 = s[1], b2 = s[2], a1 = s[4], a2 = s[5];
      var z0 = 0.0, z1 = 0.0;
      final out = List<double>.filled(y.length, 0);
      for (var i = 0; i < y.length; i++) {
        final xi = y[i];
        final yi = b0 * xi + z0;
        z0 = b1 * xi - a1 * yi + z1;
        z1 = b2 * xi - a2 * yi;
        out[i] = yi;
      }
      y = out;
    }
    return y;
  }

  static double _mean(List<double> x) {
    var sum = 0.0;
    for (final v in x) {
      sum += v;
    }
    return sum / x.length;
  }

  /// One window: remove mean → band-pass → z-score → clip.
  static List<double> preprocessWindow(List<double> window, EcgModelConfig c) {
    final m0 = _mean(window);
    final filtered = sosfilt(c.filterSos, [for (final v in window) v - m0]);
    final m = _mean(filtered);
    var sq = 0.0;
    for (final v in filtered) {
      sq += (v - m) * (v - m);
    }
    final std = math.sqrt(sq / filtered.length);
    return [
      for (final v in filtered)
        ((v - m) / (std + c.zscoreEps)).clamp(-c.clip, c.clip).toDouble(),
    ];
  }

  /// Model input from the latest raw samples at [fsIn] Hz, or null when there
  /// is not yet a full window.
  static Float32List? prepare(List<double> recent, int fsIn, EcgModelConfig c) {
    final resampled = resampleLinear(recent, fsIn, c.sampleRateHz);
    if (resampled.length < c.windowSamples) return null;
    final window = resampled.sublist(resampled.length - c.windowSamples);
    return Float32List.fromList(preprocessWindow(window, c));
  }
}
