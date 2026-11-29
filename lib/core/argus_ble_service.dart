// ARGUS BLE receiver: readings and raw ECG from the ESP32 over Bluetooth LE.
//
// Usage:
//   final argus = ArgusBle();
//   await argus.connect();
//   argus.readings.listen((m) {
//     switch (m['type']) {
//       case 'bladder': print('${m['volume_ml']} mL  ${m['status']}'); break;
//       case 'temp':    print('${m['temp_c']} C'); break;
//       case 'spo2':    print('SpO2 ${m['spo2']}  PR ${m['pr']}'); break;
//       case 'ecg':     print('HR ${m['hr']}  leads ${m['leads_on']}'); break;
//     }
//   });
//   argus.ecgSamples.listen((chunk) => myEcgBuffer.addAll(chunk)); // AI model input
//
// Protocol details: ARGUS_BLE_PROTOCOL.md (firmware side, MobileLink.cpp).

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class ArgusBle {
  // Must match MobileLink.cpp on the ESP32.
  static final Guid serviceUuid = Guid('80744451-7680-43cd-82dc-fbcd0654cb2a');
  static final Guid readingsUuid = Guid('a3ca7f77-d15d-4814-832c-679845ff8940');
  static final Guid ecgRawUuid = Guid('b73f029c-e5fd-413a-b394-84650d6e6cd2');

  /// Nominal sample rate of the raw ECG stream.
  static const int ecgSampleRateHz = 250;

  final _readings = StreamController<Map<String, dynamic>>.broadcast();
  final _ecgSamples = StreamController<List<int>>.broadcast();

  /// One JSON message for every new reading, plus a status message
  /// once a second for the page that is open on the device.
  Stream<Map<String, dynamic>> get readings => _readings.stream;

  /// Raw ECG ADC samples (0..4095), 25 per chunk (100 ms).
  Stream<List<int>> get ecgSamples => _ecgSamples.stream;

  /// Number of ECG packets lost over the air since connecting.
  int droppedEcgPackets = 0;

  BluetoothDevice? _device;
  int? _lastEcgSequence;

  BluetoothDevice? get device => _device;

  /// Scans for the ARGUS device, connects and subscribes to both
  /// characteristics. Throws TimeoutException if no device is found.
  Future<void> connect({
    Duration scanTimeout = const Duration(seconds: 10),
  }) async {
    await FlutterBluePlus.adapterState
        .where((state) => state == BluetoothAdapterState.on)
        .first;

    final found = Completer<BluetoothDevice>();
    final scanSub = FlutterBluePlus.onScanResults.listen((results) {
      if (results.isNotEmpty && !found.isCompleted) {
        found.complete(results.last.device);
      }
    });
    FlutterBluePlus.cancelWhenScanComplete(scanSub);

    final BluetoothDevice device;
    try {
      await FlutterBluePlus.startScan(
        withServices: [serviceUuid],
        timeout: scanTimeout,
      );
      device = await found.future.timeout(scanTimeout);
    } finally {
      await FlutterBluePlus.stopScan();
    }

    // On Android this also requests MTU 512 (messages are at most 128 bytes).
    await device.connect(license: License.free);
    _device = device;
    _lastEcgSequence = null;
    droppedEcgPackets = 0;

    // Must be called again after every reconnection.
    final services = await device.discoverServices();
    final service = services.firstWhere((s) => s.uuid == serviceUuid);
    final readingsChar = service.characteristics.firstWhere(
      (c) => c.uuid == readingsUuid,
    );
    final ecgChar = service.characteristics.firstWhere(
      (c) => c.uuid == ecgRawUuid,
    );

    final readingsSub = readingsChar.onValueReceived.listen(_onReading);
    final ecgSub = ecgChar.onValueReceived.listen(_onEcgPacket);
    device.cancelWhenDisconnected(readingsSub);
    device.cancelWhenDisconnected(ecgSub);

    await readingsChar.setNotifyValue(true);
    await ecgChar.setNotifyValue(true);
  }

  Future<void> disconnect() async {
    await _device?.disconnect();
    _device = null;
  }

  void _onReading(List<int> value) {
    try {
      final message = jsonDecode(utf8.decode(value));
      if (message is Map<String, dynamic>) _readings.add(message);
    } on FormatException {
      // Ignore a corrupted message; the next one arrives within a second.
    }
  }

  void _onEcgPacket(List<int> value) {
    if (value.length < 4) return;

    final data = ByteData.sublistView(Uint8List.fromList(value));
    final sequence = data.getUint16(0, Endian.little);

    final last = _lastEcgSequence;
    if (last != null) {
      final expected = (last + 1) & 0xFFFF;
      droppedEcgPackets += (sequence - expected) & 0xFFFF;
    }
    _lastEcgSequence = sequence;

    final count = (value.length - 2) ~/ 2;
    _ecgSamples.add(
      List<int>.generate(
        count,
        (i) => data.getUint16(2 + 2 * i, Endian.little),
      ),
    );
  }

  void dispose() {
    _readings.close();
    _ecgSamples.close();
  }
}
