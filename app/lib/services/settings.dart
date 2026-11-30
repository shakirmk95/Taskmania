import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/rules.dart';

/// Device-local preferences.
class AppSettings extends ChangeNotifier {
  final SharedPreferences prefs;
  AppSettings(this.prefs);

  static Future<AppSettings> load() async => AppSettings(await SharedPreferences.getInstance());

  int _int(String k, int d) => prefs.getInt(k) ?? d;

  int get startLeadMin => _int('startLeadMin', 10);
  int get dueLeadMin => _int('dueLeadMin', 60);
  int get allDayReminderHour => _int('allDayReminderHour', 9);
  int get defaultNagMin => _int('defaultNagMin', 0);
  int get urgentWithinHours => _int('urgentWithinHours', 48);
  bool get riskAlerts => prefs.getBool('riskAlerts') ?? true;
  String get themeMode => prefs.getString('themeMode') ?? 'system';
  /// Keep a foreground service (persistent notification) so the app process – and live sync –
  /// is never killed. Off by default: periodic WorkManager sync + alarms already cover reminders.
  bool get keepRunning => prefs.getBool('keepRunning') ?? false;
  bool get askedPermissions => prefs.getBool('askedPermissions') ?? false;
  /// The one-time "keep running / battery optimisation" prompt was shown.
  bool get askedBattery => prefs.getBool('askedBattery') ?? false;

  /// Mirror dated tasks into a phone calendar.
  bool get calExport => prefs.getBool('calExport') ?? false;
  /// Target calendar id; -1 = the phone-only "Taskmania" calendar.
  int get calExportId => _int('calExportId', -1);
  /// Phone calendars whose events are shown in Today and Timeline.
  List<int> get calShowIds =>
      (prefs.getStringList('calShowIds') ?? const []).map(int.tryParse).whereType<int>().toList();

  Future<void> setCalShowIds(List<int> ids) async {
    await prefs.setStringList('calShowIds', ids.map((e) => '$e').toList());
    notifyListeners();
  }

  Future<void> setInt(String key, int v) async {
    await prefs.setInt(key, v);
    notifyListeners();
  }

  Future<void> setBool(String key, bool v) async {
    await prefs.setBool(key, v);
    notifyListeners();
  }

  Future<void> setString(String key, String v) async {
    await prefs.setString(key, v);
    notifyListeners();
  }

  RuleSettings get rules => RuleSettings(
        startLeadMin: startLeadMin,
        dueLeadMin: dueLeadMin,
        urgentWithinHours: urgentWithinHours,
      );
}
