import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../app_state.dart';
import '../ecg_buffer.dart';

/// Records raw ECG from the device to a JSON file, to test (and later
/// fine-tune) the AI model on real ARGUS + AD8232 signals.
///
/// Files go to `argus_recordings/` in the app's external files folder on
/// Android (`Android/data/<app>/files/`, reachable over USB) or its documents
/// folder elsewhere. `ml/argus_ecg_training.ipynb` (section 9) reads them.
class EcgRecorder extends ChangeNotifier {
  EcgRecorder({Future<String> Function(String name, String json)? writer})
    : _writer = writer ?? _writeFile;

  static final EcgRecorder instance = EcgRecorder();

  static const int seconds = 30;

  /// Recording is only offered where files can be written.
  static bool get supported => !kIsWeb;

  final Future<String> Function(String name, String json) _writer;

  bool recording = false;
  bool saving = false;
  String? lastSavedPath;
  String? error;

  final List<num> _samples = [];
  int _fs = 250;
  DateTime? _startedAt;

  double get recordedSeconds => _samples.length / _fs;

  void start() {
    if (recording || saving) return;
    _samples.clear();
    _startedAt = DateTime.now();
    error = null;
    lastSavedPath = null;
    recording = true;
    EcgBuffer.instance.onSamples = _onSamples;
    notifyListeners();
  }

  void cancel() {
    if (!recording) return;
    _detach();
    _samples.clear();
    recording = false;
    notifyListeners();
  }

  void _detach() {
    if (EcgBuffer.instance.onSamples == _onSamples) {
      EcgBuffer.instance.onSamples = null;
    }
  }

  void _onSamples(List<num> values, int fs) {
    if (!recording) return;
    if (_samples.isNotEmpty && fs != _fs) {
      // The sample rate changed mid-recording: the file would be wrong.
      _detach();
      recording = false;
      error = tr(
        'Sample rate changed, recording stopped.',
        'تغيّر معدل العينات، فتوقف التسجيل.',
      );
      notifyListeners();
      return;
    }
    _fs = fs;
    _samples.addAll(values);
    if (_samples.length >= _fs * seconds) {
      _samples.removeRange(_fs * seconds, _samples.length);
      _finish();
    } else {
      notifyListeners();
    }
  }

  Future<void> _finish() async {
    _detach();
    recording = false;
    saving = true;
    notifyListeners();
    final started = _startedAt ?? DateTime.now();
    final stamp = started
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    try {
      lastSavedPath = await _writer(
        'argus_ecg_$stamp.json',
        encodeRecording(List.of(_samples), _fs, started),
      );
    } catch (e) {
      debugPrint('ECG recorder: save failed: $e');
      error = tr('Could not save the recording.', 'تعذّر حفظ التسجيل.');
    } finally {
      saving = false;
      _samples.clear();
      notifyListeners();
    }
  }

  /// File content. `label` stays null until someone who can read ECG fills
  /// it in (Normal, AF, Other or Noisy) for fine-tuning.
  static String encodeRecording(List<num> samples, int fs, DateTime started) =>
      jsonEncode({
        'format': 1,
        'source': 'ARGUS ESP32 + AD8232',
        'sample_rate_hz': fs,
        'recorded_at': started.toUtc().toIso8601String(),
        'seconds': samples.length / fs,
        'label': null,
        'samples': samples,
      });

  static Future<String> _writeFile(String name, String json) async {
    final base = Platform.isAndroid
        ? (await getExternalStorageDirectory() ??
              await getApplicationDocumentsDirectory())
        : await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/argus_recordings');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$name');
    await file.writeAsString(json);
    return file.path;
  }
}
