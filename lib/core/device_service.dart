import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'alarm_service.dart';
import 'argus_ble_service.dart';
import 'ecg_buffer.dart';
import 'notification_service.dart';
import 'settings_store.dart';
import 'vitals_store.dart';

enum DeviceStatus { off, connecting, connected, lost }

/// Connects to the ESP32 over Wi-Fi (WebSocket) or Bluetooth LE ([ArgusBle])
/// and feeds [VitalsStore] and [EcgBuffer].
///
/// Bluetooth sends one message per sensor ({"type":"ecg","hr":..,
/// "leads_on":..}, {"type":"spo2",...}, {"type":"temp",...},
/// {"type":"bladder","volume_ml":...}) plus raw ECG packets; they are merged
/// here into one [VitalsData].
///
/// Messages (JSON text) from the device:
///   {"t":"vitals","hr":78,"spo2":98,"rr":16,"temp":36.7,"imp":40.0,
///    "leadOff":false,"irregular":false}                 about once a second
///   {"t":"ecg","fs":250,"s":[512,520,...]}               about 10 times a second
///
/// With no address saved, the app keeps showing demo data. With an address,
/// demo data is turned off and a lost connection is reported (never faked).
class DeviceService extends ChangeNotifier {
  DeviceService._();
  static final DeviceService instance = DeviceService._();

  static const Duration silenceLimit = Duration(seconds: 5);
  static const Duration retryEvery = Duration(seconds: 3);

  DeviceStatus status = DeviceStatus.off;
  String lastError = '';
  DateTime? lastMessage;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _watchdog;
  Timer? _retry;
  bool _wanted = false;
  bool _notifiedLost = false;

  /// True from the moment the connection is lost until it comes back (also
  /// while reconnecting), so the alarm does not stop during retries.
  bool _deviceAlarm = false;
  int _attempt = 0; // ignores callbacks from old connections

  // ----- Bluetooth -----
  final ArgusBle _ble = ArgusBle();
  StreamSubscription<Map<String, dynamic>>? _bleReadingsSub;
  StreamSubscription<List<int>>? _bleEcgSub;
  StreamSubscription<BluetoothConnectionState>? _bleStateSub;
  bool _bleActive = false;

  /// Last value of each Bluetooth reading and when it arrived.
  final Map<String, (num, DateTime)> _bleValues = {};
  bool? _bleLeadsOn;

  /// A Bluetooth reading older than this is shown as "--".
  static const Duration bleValueMaxAge = Duration(seconds: 10);

  bool get connected => status == DeviceStatus.connected;

  /// True when the current (or wanted) connection is Bluetooth.
  bool get usingBluetooth => SettingsStore.instance.useBluetooth;

  /// True when an address is saved and the app should be using the device.
  bool get wanted => _wanted;

  /// Connects using the address saved in Settings (call after login and
  /// after the address changes). Does nothing if no address is saved.
  Future<void> start() async {
    final host = SettingsStore.instance.deviceHost.trim();
    if (host.isEmpty && !SettingsStore.instance.useBluetooth) {
      await stop();
      return;
    }
    _wanted = true;
    _retry?.cancel();
    _retry = null;
    VitalsStore.instance.useDevice();
    await _open();
  }

  /// Disconnects and goes back to the demo data.
  Future<void> stop() async {
    _wanted = false;
    _retry?.cancel();
    _retry = null;
    await _close();
    _deviceAlarm = false;
    _setStatus(DeviceStatus.off);
    _notifiedLost = false;
    EcgBuffer.instance.clear();
    VitalsStore.instance.useSimulation();
  }

  Future<void> _open() async {
    await _close();
    final settings = SettingsStore.instance;
    final attempt = ++_attempt;
    _setStatus(DeviceStatus.connecting);

    if (settings.useBluetooth) {
      await _openBle(attempt);
      return;
    }

    try {
      final uri = Uri.parse(
        'ws://${settings.deviceHost}:${settings.devicePort}',
      );
      final channel = WebSocketChannel.connect(uri);
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 5));
      if (attempt != _attempt) return;

      _sub = channel.stream.listen(
        _onMessage,
        onError: (Object e) {
          if (attempt == _attempt) _lost('$e');
        },
        onDone: () {
          if (attempt == _attempt) _lost('Connection closed');
        },
        cancelOnError: true,
      );
      _onConnected();
    } catch (e) {
      if (attempt == _attempt) _lost('$e');
    }
  }

  void _onConnected() {
    lastMessage = DateTime.now();
    _deviceAlarm = false;
    _setStatus(DeviceStatus.connected);
    _notifiedLost = false;
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
      final last = lastMessage;
      if (connected &&
          last != null &&
          DateTime.now().difference(last) > silenceLimit) {
        _lost('No data from the device');
      }
    });
  }

  Future<void> _openBle(int attempt) async {
    try {
      if (!await FlutterBluePlus.isSupported) {
        throw 'Bluetooth is not available on this device';
      }
      // The adapter reports "unknown" for a moment after the app starts.
      final state = await FlutterBluePlus.adapterState
          .where((s) => s != BluetoothAdapterState.unknown)
          .first
          .timeout(const Duration(seconds: 3));
      if (state != BluetoothAdapterState.on) {
        throw 'Bluetooth is turned off';
      }

      await _ble.connect();
      if (attempt != _attempt || !_wanted) {
        await _ble.disconnect();
        return;
      }

      _bleValues.clear();
      _bleLeadsOn = null;
      _bleReadingsSub = _ble.readings.listen(_onBleReading);
      _bleEcgSub = _ble.ecgSamples.listen((chunk) {
        lastMessage = DateTime.now();
        EcgBuffer.instance.add(chunk, sampleRate: ArgusBle.ecgSampleRateHz);
      });
      _bleStateSub = _ble.device?.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected && attempt == _attempt) {
          _lost('Bluetooth disconnected');
        }
      });
      _bleActive = true;
      _onConnected();
    } on TimeoutException {
      if (attempt == _attempt) _lost('ARGUS device not found');
    } catch (e) {
      if (attempt == _attempt) _lost('$e');
    }
  }

  void _onBleReading(Map<String, dynamic> msg) {
    final now = DateTime.now();
    lastMessage = now;

    void put(String key, Object? value) {
      // A missing, null or non-positive value means "no reading".
      if (value is num && value > 0) {
        _bleValues[key] = (value, now);
      } else {
        _bleValues.remove(key);
      }
    }

    switch (msg['type']) {
      case 'ecg':
        put('hr', msg['hr']);
        final leads = msg['leads_on'];
        _bleLeadsOn = leads is bool ? leads : null;
      case 'spo2':
        put('spo2', msg['spo2']);
        put('pr', msg['pr']);
      case 'temp':
        put('temp', msg['temp_c']);
      case 'bladder':
        put('bladder', msg['volume_ml']);
      default:
        return; // status message: only keeps the connection alive
    }

    num? fresh(String key) {
      final v = _bleValues[key];
      if (v == null || now.difference(v.$2) > bleValueMaxAge) return null;
      return v.$1;
    }

    VitalsStore.instance.update(
      VitalsData(
        // Heart rate from the ECG, or the pulse rate of the oximeter.
        hr: (fresh('hr') ?? fresh('pr'))?.round(),
        spo2: fresh('spo2')?.round(),
        temp: fresh('temp')?.toDouble(),
        bladderMl: fresh('bladder')?.toDouble(),
        ecgLeadOff: _bleLeadsOn == false,
      ),
    );
  }

  Future<void> _close() async {
    _watchdog?.cancel();
    _watchdog = null;
    await _bleReadingsSub?.cancel();
    await _bleEcgSub?.cancel();
    await _bleStateSub?.cancel();
    _bleReadingsSub = null;
    _bleEcgSub = null;
    _bleStateSub = null;
    if (_bleActive) {
      _bleActive = false;
      try {
        await _ble.disconnect();
      } catch (_) {}
    }
    await _sub?.cancel();
    _sub = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void _lost(String reason) {
    if (!_wanted) return;
    lastError = reason;
    _close();
    // Old values must not stay on screen as if they were live.
    VitalsStore.instance.markNoData();
    EcgBuffer.instance.clear();
    _deviceAlarm = true;
    _setStatus(DeviceStatus.lost);
    if (!_notifiedLost) {
      _notifiedLost = true;
      NotificationService.instance.showAlarm(
        'ARGUS: device disconnected',
        'No readings from the ESP32. Trying to reconnect…',
      );
    }
    _retry?.cancel();
    _retry = Timer(retryEvery, () {
      if (_wanted) _open();
    });
  }

  void _onMessage(dynamic raw) {
    lastMessage = DateTime.now();
    try {
      final msg = jsonDecode(raw as String) as Map<String, dynamic>;
      switch (msg['t']) {
        case 'vitals':
          VitalsStore.instance.update(
            VitalsData(
              // A missing field (or null) means "no reading", never 0.
              hr: (msg['hr'] as num?)?.round(),
              spo2: (msg['spo2'] as num?)?.round(),
              rr: (msg['rr'] as num?)?.round(),
              temp: (msg['temp'] as num?)?.toDouble(),
              impedance: (msg['imp'] as num?)?.toDouble(),
              ecgLeadOff: msg['leadOff'] == true,
              ecgIrregular: msg['irregular'] == true,
            ),
          );
        case 'ecg':
          final list = msg['s'];
          if (list is List) {
            EcgBuffer.instance.add(
              list.whereType<num>().toList(),
              sampleRate: (msg['fs'] as num?)?.round(),
            );
          }
      }
    } catch (_) {
      // Ignore a malformed message; the next one will fix it.
    }
  }

  void _setStatus(DeviceStatus s) {
    status = s;
    SettingsStore.instance.setDeviceConnected(s == DeviceStatus.connected);
    // Losing the device is an alarm of its own (with sound).
    AlarmService.instance.setDeviceLost(_deviceAlarm);
    notifyListeners();
  }
}
