import 'dart:convert';

import 'package:argus/core/ai/ecg_recorder.dart';
import 'package:argus/core/ecg_buffer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<(String, String)> written;
  late EcgRecorder rec;

  setUp(() {
    written = [];
    rec = EcgRecorder(
      writer: (name, json) async {
        written.add((name, json));
        return '/fake/$name';
      },
    );
    EcgBuffer.instance.clear();
  });

  tearDown(() => EcgBuffer.instance.onSamples = null);

  test('records exactly 30 s, saves once, then detaches', () async {
    rec.start();
    expect(rec.recording, isTrue);
    // 31 s of samples at 250 Hz, in chunks of 25 like the device sends.
    for (var i = 0; i < 31 * 10; i++) {
      EcgBuffer.instance.add(List<int>.filled(25, 2048), sampleRate: 250);
    }
    await Future<void>.delayed(Duration.zero);

    expect(rec.recording, isFalse);
    expect(written, hasLength(1));
    expect(rec.lastSavedPath, '/fake/${written.single.$1}');
    expect(written.single.$1, startsWith('argus_ecg_'));
    expect(written.single.$1, endsWith('.json'));

    final j = jsonDecode(written.single.$2) as Map<String, dynamic>;
    expect(j['sample_rate_hz'], 250);
    expect((j['samples'] as List).length, 250 * EcgRecorder.seconds);
    expect(j['seconds'], EcgRecorder.seconds);
    expect(j['label'], isNull);
    expect(EcgBuffer.instance.onSamples, isNull);
  });

  test('cancel stops without saving', () async {
    rec.start();
    EcgBuffer.instance.add(List<int>.filled(250, 1), sampleRate: 250);
    rec.cancel();
    EcgBuffer.instance.add(List<int>.filled(250 * 40, 1), sampleRate: 250);
    await Future<void>.delayed(Duration.zero);
    expect(rec.recording, isFalse);
    expect(written, isEmpty);
    expect(EcgBuffer.instance.onSamples, isNull);
  });

  test('a sample-rate change stops the recording with an error', () async {
    rec.start();
    EcgBuffer.instance.add(List<int>.filled(250, 1), sampleRate: 250);
    EcgBuffer.instance.add(List<int>.filled(300, 1), sampleRate: 300);
    await Future<void>.delayed(Duration.zero);
    expect(rec.recording, isFalse);
    expect(rec.error, isNotNull);
    expect(written, isEmpty);
  });
}
