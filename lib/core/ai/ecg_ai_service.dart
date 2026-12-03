import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../device_service.dart';
import '../ecg_buffer.dart';
import '../vitals_store.dart';
import 'ecg_model_runner.dart';
import 'ecg_preprocessing.dart';

enum EcgAiState {
  /// [EcgAiService.start] not called yet.
  off,
  loading,

  /// No model, wrong model or unsupported platform; see [EcgAiService.message].
  unavailable,

  /// Model ready but no usable ECG (demo data, device lost, leads off,
  /// still collecting a full window).
  waiting,

  /// [EcgAiService.result] holds a fresh result.
  ready,
}

class EcgAiResult {
  final List<String> labels;
  final List<double> probabilities;
  final DateTime at;
  final double minConfidence;

  EcgAiResult(this.labels, this.probabilities, this.at, this.minConfidence);

  int get index {
    var best = 0;
    for (var i = 1; i < probabilities.length; i++) {
      if (probabilities[i] > probabilities[best]) best = i;
    }
    return best;
  }

  String get label => labels[index];
  double get confidence => probabilities[index];

  /// False when the top class is below the confidence threshold.
  bool get confident => confidence >= minConfidence;
}

/// Runs the ECG rhythm model on the last window of [EcgBuffer] every few
/// seconds while a real device is connected. It is a decision-support aid:
/// it never raises alarms.
class EcgAiService extends ChangeNotifier {
  EcgAiService._();
  static final EcgAiService instance = EcgAiService._();

  static const String configAsset = 'assets/models/model_config.json';
  static const String modelDir = 'assets/models/';

  EcgAiState state = EcgAiState.off;
  String message = '';
  EcgAiResult? result;
  EcgModelConfig? config;

  /// True while waiting only for a full window of ECG.
  bool collecting = false;

  /// Seconds of ECG collected towards a full window (while [collecting]).
  double collectedSeconds = 0;

  EcgModelRunner? _runner;
  Timer? _timer;
  bool _busy = false;

  /// Loads the model once and starts the periodic analysis. Safe to call
  /// many times.
  Future<void> start() async {
    if (state != EcgAiState.off) return;
    _set(
      EcgAiState.loading,
      tr('Loading AI model…', 'جارٍ تحميل نموذج الذكاء الاصطناعي…'),
    );

    final EcgModelConfig c;
    try {
      final text = await rootBundle.loadString(configAsset);
      c = EcgModelConfig.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('ECG AI: no model config: $e');
      _set(
        EcgAiState.unavailable,
        tr(
          'AI model not installed. Train it with ml/argus_ecg_training.ipynb '
              'and copy the files to assets/models/.',
          'نموذج الذكاء الاصطناعي غير مثبّت. درّبه بـ ml/argus_ecg_training.ipynb '
              'وانسخ الملفات إلى assets/models/.',
        ),
      );
      return;
    }
    if (c.windowSeconds > EcgBuffer.seconds) {
      _set(
        EcgAiState.unavailable,
        tr(
          'The model needs ${c.windowSeconds} s of ECG but the app keeps '
              '${EcgBuffer.seconds} s.',
          'النموذج يحتاج ${c.windowSeconds} ث من ECG والتطبيق يحتفظ بـ '
              '${EcgBuffer.seconds} ث فقط.',
        ),
      );
      return;
    }

    try {
      _runner = await EcgModelRunner.load(
        modelDir + c.modelFile,
        inputLength: c.windowSamples,
        outputLength: c.labels.length,
      );
    } on UnsupportedError catch (e) {
      debugPrint('ECG AI: ${e.message}');
      _set(
        EcgAiState.unavailable,
        tr(
          'The ECG AI runs on Android and iOS only.',
          'تحليل ECG بالذكاء الاصطناعي متاح على Android و iOS فقط.',
        ),
      );
      return;
    } catch (e) {
      debugPrint('ECG AI: model failed to load: $e');
      _set(
        EcgAiState.unavailable,
        tr(
          'Could not load the AI model.',
          'تعذّر تحميل نموذج الذكاء الاصطناعي.',
        ),
      );
      return;
    }

    config = c;
    _set(EcgAiState.waiting, '');
    _timer = Timer.periodic(c.runEvery, (_) => _tick());
    unawaited(_tick());
  }

  /// Why the ECG cannot be analysed right now, or null when it can.
  String? _waitReason() {
    if (!VitalsStore.instance.usingDevice) {
      return tr(
        'Connect the ARGUS device to analyse the ECG.',
        'وصّل جهاز ARGUS لتحليل ECG.',
      );
    }
    if (!DeviceService.instance.connected) {
      return tr('Device not connected.', 'الجهاز غير متصل.');
    }
    if (VitalsStore.instance.vitals.value.ecgLeadOff) {
      return tr(
        'ECG leads off — check the electrodes.',
        'أقطاب ECG منفصلة — افحص الأقطاب.',
      );
    }
    return null;
  }

  Future<void> _tick() async {
    final c = config, runner = _runner;
    if (_busy || c == null || runner == null) return;

    final reason = _waitReason();
    if (reason != null) {
      result = null;
      _set(EcgAiState.waiting, reason);
      return;
    }

    final buffer = EcgBuffer.instance;
    final input = EcgPreprocessor.prepare(buffer.samples, buffer.fs, c);
    if (input == null) {
      result = null;
      collectedSeconds = math.min(
        buffer.samples.length / buffer.fs,
        c.windowSeconds,
      );
      _set(
        EcgAiState.waiting,
        tr('Collecting ECG…', 'جارٍ جمع إشارة ECG…'),
        collecting: true,
      );
      return;
    }

    _busy = true;
    try {
      final probs = await runner.run(input);
      // The device may have dropped while the model was running.
      if (_waitReason() != null) return;
      result = EcgAiResult(c.labels, probs, DateTime.now(), c.minConfidence);
      _set(EcgAiState.ready, '');
    } catch (e) {
      debugPrint('ECG AI: inference failed: $e');
      result = null;
      _set(
        EcgAiState.waiting,
        tr('Analysis failed, retrying…', 'فشل التحليل، جارٍ إعادة المحاولة…'),
      );
    } finally {
      _busy = false;
    }
  }

  void _set(EcgAiState s, String msg, {bool collecting = false}) {
    state = s;
    message = msg;
    this.collecting = collecting;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _runner?.close();
    super.dispose();
  }
}
