// Unit tests for the app's monitoring logic (no Firebase, no UI).

import 'package:argus/core/alarm_service.dart';
import 'package:argus/core/auth_service.dart';
import 'package:argus/core/ews.dart';
import 'package:argus/core/gcs.dart';
import 'package:argus/core/settings_store.dart';
import 'package:argus/core/vitals_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VitalsData', () {
    test('missing readings are shown as "--", never as 0', () {
      expect(showInt(null), '--');
      expect(showDouble(null, 1), '--');
      expect(showInt(72), '72');
      expect(showDouble(36.66, 1), '36.7');
      expect(VitalsData.none.hasAny, isFalse);
    });

    test('bladder filling maps 40–180 Ω to 0–100 % and clamps', () {
      expect(const VitalsData(impedance: 40).bladderPercent, 0);
      expect(const VitalsData(impedance: 110).bladderPercent, 50);
      expect(const VitalsData(impedance: 180).bladderPercent, 100);
      expect(const VitalsData(impedance: 10).bladderPercent, 0);
      expect(const VitalsData(impedance: 400).bladderPercent, 100);
      expect(const VitalsData().bladderPercent, isNull);
    });
  });

  group('Early warning score', () {
    test('no readings gives NO DATA, not a "low risk" score of 0', () {
      final r = Ews.compute(VitalsData.none);
      expect(r.noData, isTrue);
      expect(r.missing, 4);
      expect(r.label, 'NO DATA');
    });

    test('normal readings score 0 and are low risk', () {
      final r = Ews.compute(
        const VitalsData(hr: 75, spo2: 98, rr: 16, temp: 36.8),
      );
      expect(r.score, 0);
      expect(r.risk, EwsRisk.low);
      expect(r.label, 'LOW RISK');
    });

    test('one very abnormal reading is never low risk', () {
      // SpO₂ 88 % alone is 3 points (total below the medium threshold).
      final r = Ews.compute(
        const VitalsData(hr: 75, spo2: 88, rr: 16, temp: 36.8),
      );
      expect(r.score, 3);
      expect(r.risk, EwsRisk.medium);
    });

    test('several abnormal readings add up to high risk', () {
      final r = Ews.compute(
        const VitalsData(hr: 135, spo2: 90, rr: 26, temp: 39.5),
      );
      expect(r.score, 3 + 3 + 3 + 2);
      expect(r.risk, EwsRisk.high);
    });

    test('a partial score is marked as PARTIAL', () {
      final r = Ews.compute(const VitalsData(hr: 75, spo2: 98));
      expect(r.missing, 2);
      expect(r.label, 'LOW RISK • PARTIAL');
    });

    const normal = VitalsData(hr: 75, spo2: 98, rr: 16, temp: 36.8);
    final now = DateTime(2026, 1, 1, 12);
    Gcs gcs(int e, int v, int m, {Duration ago = Duration.zero}) =>
        Gcs(eye: e, verbal: v, motor: m, time: now.subtract(ago));

    test('without a GCS the score is out of 12', () {
      final r = Ews.compute(normal, now: now);
      expect(r.maxScore, 12);
      expect(r.gcs, isNull);
    });

    test('GCS 15 adds no points and makes the score out of 15', () {
      final r = Ews.compute(normal, gcs: gcs(4, 5, 6), now: now);
      expect(r.maxScore, 15);
      expect(r.score, 0);
      expect(r.risk, EwsRisk.low);
    });

    test('GCS below 15 adds 3 points and is never low risk', () {
      final r = Ews.compute(normal, gcs: gcs(4, 4, 6), now: now);
      expect(r.score, 3);
      expect(r.risk, EwsRisk.medium);
    });

    test('a GCS older than 4 hours is not used', () {
      final r = Ews.compute(
        normal,
        gcs: gcs(1, 1, 1, ago: const Duration(hours: 5)),
        now: now,
      );
      expect(r.gcs, isNull);
      expect(r.score, 0);
      expect(r.maxScore, 12);
    });
  });

  group('Glasgow Coma Scale', () {
    Gcs g(int e, int v, int m) =>
        Gcs(eye: e, verbal: v, motor: m, time: DateTime(2026));

    test('total and severity bands', () {
      expect(g(4, 5, 6).total, 15);
      expect(g(4, 5, 6).alert, isTrue);
      expect(g(4, 4, 5).severity, GcsSeverity.mild); // 13
      expect(g(3, 3, 6).severity, GcsSeverity.moderate); // 12
      expect(g(2, 2, 5).severity, GcsSeverity.moderate); // 9
      expect(g(2, 2, 4).severity, GcsSeverity.severe); // 8
      expect(g(1, 1, 1).total, 3);
      expect(g(3, 4, 5).breakdown, 'E3 V4 M5');
    });

    test('saved data round-trips and bad data is rejected', () {
      final a = g(3, 4, 5);
      final b = Gcs.fromJson(a.toJson())!;
      expect(b.breakdown, a.breakdown);
      expect(b.time, a.time);
      expect(Gcs.fromJson({'e': 5, 'v': 4, 'm': 5, 't': 0}), isNull);
      expect(Gcs.fromJson('nonsense'), isNull);
    });
  });

  group('Alarm limits', () {
    test('valid limits are accepted', () {
      expect(AlarmService.checkLimits(AlarmParam.heartRate, 50, 120), isNull);
    });

    test('low must be below high', () {
      expect(
        AlarmService.checkLimits(AlarmParam.heartRate, 120, 120),
        isNotNull,
      );
    });

    test('limits outside the allowed range are refused', () {
      // A high limit of 999 would silently switch the alarm off.
      expect(
        AlarmService.checkLimits(AlarmParam.heartRate, 50, 999),
        isNotNull,
      );
      expect(AlarmService.checkLimits(AlarmParam.spo2, 10, 100), isNotNull);
    });

    test('bladder only checks its high limit', () {
      expect(AlarmService.checkLimits(AlarmParam.bladder, 0, 80), isNull);
    });
  });

  group('Temperature unit', () {
    final settings = SettingsStore.instance;
    tearDown(() => settings.tempUnit = TempUnit.celsius);

    test('values are stored in °C and converted for display', () {
      settings.tempUnit = TempUnit.fahrenheit;
      expect(settings.tempSymbol, '°F');
      expect(settings.toDisplayTemp(37), closeTo(98.6, 1e-9));
      expect(settings.fromDisplayTemp(98.6), closeTo(37, 1e-9));
      expect(AlarmService.formatNumber(AlarmParam.temperature, 37), '98.6');
    });
  });

  group('Alarm evaluation', () {
    final alarms = AlarmService.instance;
    final store = VitalsStore.instance;

    setUp(() {
      alarms.resetLimits();
      alarms.init();
    });
    tearDown(() {
      alarms.stopMonitoring();
      store.update(VitalsData.none);
    });

    test('a reading above the limit starts one alarm and logs it once', () {
      store.update(const VitalsData(hr: 130));
      expect(alarms.levels[AlarmParam.heartRate], AlarmLevel.high);
      expect(alarms.activeCount, 1);

      // Still high on the next reading: no second log entry.
      store.update(const VitalsData(hr: 131));
      expect(alarms.history.length, 1);
      expect(alarms.history.first.param, AlarmParam.heartRate);
    });

    test('an alarm clears only after the value is back by the margin', () {
      store.update(const VitalsData(hr: 125)); // limit 120
      expect(alarms.levels[AlarmParam.heartRate], AlarmLevel.high);

      // 119 is inside the limit but within the 3 BPM margin: stays on.
      store.update(const VitalsData(hr: 119));
      expect(alarms.levels[AlarmParam.heartRate], AlarmLevel.high);

      store.update(const VitalsData(hr: 110));
      expect(alarms.levels[AlarmParam.heartRate], AlarmLevel.normal);
      expect(alarms.activeCount, 0);
    });

    test('a missing reading never raises an alarm', () {
      store.update(const VitalsData(spo2: 98));
      expect(alarms.activeCount, 0);
      expect(alarms.statusLabel(AlarmParam.heartRate), 'NO DATA');
    });

    test('ECG lead-off is an alert', () {
      store.update(const VitalsData(ecgLeadOff: true));
      expect(alarms.levels[AlarmParam.ecg], AlarmLevel.alert);
      expect(alarms.history.first.message, 'ECG leads disconnected');
    });

    test('losing the device is logged once and counts as an active alarm', () {
      alarms.setDeviceLost(true);
      alarms.setDeviceLost(true); // still lost: no second entry
      expect(alarms.activeCount, 1);
      expect(alarms.history.length, 1);
      expect(alarms.history.first.isDevice, isTrue);
      expect(alarms.history.first.label, 'Device');
      expect(alarms.history.first.message, 'Device disconnected');

      alarms.setDeviceLost(false);
      expect(alarms.activeCount, 0);
      expect(alarms.history.length, 1); // the log keeps the event
    });

    test('a disabled alarm stays quiet', () {
      alarms.limits[AlarmParam.heartRate]!.enabled = false;
      store.update(const VitalsData(hr: 200));
      expect(alarms.levels[AlarmParam.heartRate], AlarmLevel.normal);
    });
  });

  group('Allowed emails', () {
    test('the admin account can sign in but not sign up', () {
      expect(AuthService.canSignIn('admin@argus.app'), isTrue);
      expect(AuthService.canSignIn(' Admin@Argus.app '), isTrue);
      expect(AuthService.isAllowedEmail('admin@argus.app'), isFalse);
    });

    test('Gmail can sign in and sign up; other domains cannot', () {
      expect(AuthService.canSignIn('sara@gmail.com'), isTrue);
      expect(AuthService.isAllowedEmail('sara@gmail.com'), isTrue);
      expect(AuthService.canSignIn('sara@argus.app'), isFalse);
      expect(AuthService.canSignIn('sara@yahoo.com'), isFalse);
    });
  });
}
