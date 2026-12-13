import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';

enum GcsSeverity { mild, moderate, severe }

/// One Glasgow Coma Scale assessment, entered by a nurse or doctor.
///
/// E (eyes) 1–4, V (verbal) 1–5, M (motor) 1–6. Total 3–15.
class Gcs {
  final int eye;
  final int verbal;
  final int motor;
  final DateTime time;

  Gcs({
    required this.eye,
    required this.verbal,
    required this.motor,
    required this.time,
  }) : assert(eye >= 1 && eye <= 4),
       assert(verbal >= 1 && verbal <= 5),
       assert(motor >= 1 && motor <= 6);

  static const int minTotal = 3;
  static const int maxTotal = 15;

  /// After this time the assessment is too old to be used in the early
  /// warning score (the patient has to be assessed again).
  static const Duration validFor = Duration(hours: 4);

  int get total => eye + verbal + motor;

  /// Fully alert patient (the "A" of ACVPU in NEWS2).
  bool get alert => total == maxTotal;

  /// 13–15 mild, 9–12 moderate, 3–8 severe.
  GcsSeverity get severity => total >= 13
      ? GcsSeverity.mild
      : total >= 9
      ? GcsSeverity.moderate
      : GcsSeverity.severe;

  /// Clinical short form, e.g. "E4 V5 M6".
  String get breakdown => 'E$eye V$verbal M$motor';

  bool isStaleAt(DateTime now) => now.difference(time) > validFor;

  Map<String, dynamic> toJson() => {
    'e': eye,
    'v': verbal,
    'm': motor,
    't': time.millisecondsSinceEpoch,
  };

  /// Null when [json] is not a valid assessment.
  static Gcs? fromJson(Object? json) {
    if (json is! Map) return null;
    final e = json['e'], v = json['v'], m = json['m'], t = json['t'];
    if (e is! int || v is! int || m is! int || t is! int) return null;
    if (e < 1 || e > 4 || v < 1 || v > 5 || m < 1 || m > 6) return null;
    return Gcs(
      eye: e,
      verbal: v,
      motor: m,
      time: DateTime.fromMillisecondsSinceEpoch(t),
    );
  }
}

/// The GCS assessments of the patient, newest first, saved on the device for
/// each account (like the patient profile).
class GcsStore extends ChangeNotifier {
  GcsStore._();
  static final GcsStore instance = GcsStore._();

  static const int keep = 50;

  final List<Gcs> _history = [];

  /// Newest first.
  List<Gcs> get history => List.unmodifiable(_history);

  /// The last assessment, or null if the patient was never assessed.
  Gcs? get latest => _history.isEmpty ? null : _history.first;

  static String? get _key {
    final uid = AuthService.uid;
    return uid.isEmpty ? null : 'gcs_history_$uid';
  }

  Future<void> add(Gcs gcs) async {
    _history.insert(0, gcs);
    if (_history.length > keep) _history.removeRange(keep, _history.length);
    notifyListeners();
    await _save();
  }

  /// Loads the signed-in account's assessments.
  Future<void> load() async {
    _history.clear();
    final key = _key;
    if (key != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final text = prefs.getString(key);
        final data = text == null ? null : jsonDecode(text);
        if (data is List) {
          _history.addAll(data.map(Gcs.fromJson).whereType<Gcs>());
          _history.sort((a, b) => b.time.compareTo(a.time));
        }
      } catch (_) {
        // Unreadable data: start with no assessments.
      }
    }
    notifyListeners();
  }

  /// Forgets the assessments in memory (on logout). The saved copy stays.
  void clear() {
    _history.clear();
    notifyListeners();
  }

  Future<void> _save() async {
    final key = _key;
    if (key == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode([for (final g in _history) g.toJson()]),
      );
    } catch (_) {
      // Saving is best-effort.
    }
  }
}
