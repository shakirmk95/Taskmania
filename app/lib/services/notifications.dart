import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../background.dart';
import '../data/local_store.dart';
import '../data/repository.dart';
import '../domain/models.dart';
import '../domain/rules.dart';
import '../domain/smart_parser.dart';
import 'settings.dart';
import 'widget_sync.dart';

const _actDone = 'done';
const _actSnooze = 'snooze';

/// Notification taps with an action button while the app is not running end up here
/// (separate isolate). We open the local DB directly; changes are pushed on next app start.
@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse r) async {
  try {
    await NotificationService.instance.init(background: true);
    await NotificationService.instance.handleAction(r, repo: null);
  } catch (e) {
    debugPrint('background notification action failed: $e');
  }
}

class PlannedNotification {
  final int id;
  final DateTime at;
  final String title;
  final String body;
  final String taskId;
  final bool alert; // deadline/risk channel vs reminder channel
  PlannedNotification(this.id, this.at, this.title, this.body, this.taskId, {this.alert = false});
}

class NotificationService {
  NotificationService._();
  static final instance = NotificationService._();

  final plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// Task id from a tapped notification, consumed by the UI to open the task.
  final ValueNotifier<String?> openTask = ValueNotifier(null);

  Repository? repo;
  AppSettings? settings;
  Timer? _debounce;

  /// Desktop has no OS-level scheduled notifications: the daemon keeps the plan in memory
  /// and fires due entries from a timer (see [_fireDue]).
  static bool get _desktop => !Platform.isAndroid;
  final Map<int, PlannedNotification> _desktopPlan = {};
  final Map<int, PlannedNotification> _desktopSnoozed = {};
  Timer? _desktopTick;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Linux notifications go over the D-Bus session bus; without one (minimal sessions, WSL)
  /// the plugin would throw from a stream listener, so skip it and keep the app working.
  bool _noBus = false;

  static bool _hasSessionBus() {
    final env = Platform.environment;
    final addr = env['DBUS_SESSION_BUS_ADDRESS'];
    if (addr != null && addr.isNotEmpty) {
      final m = RegExp(r'path=([^,;]+)').firstMatch(addr);
      return m == null || File(m.group(1)!).existsSync(); // abstract sockets: assume present
    }
    final run = env['XDG_RUNTIME_DIR'];
    return run != null && File('$run/bus').existsSync();
  }

  Future<void> init({bool background = false}) async {
    if (_ready) return;
    if (Platform.isLinux && !_hasSessionBus()) {
      debugPrint('No D-Bus session bus: desktop notifications are disabled');
      _noBus = true;
      _ready = true;
      _desktopTick ??= Timer.periodic(const Duration(seconds: 15), (_) => _fireDue());
      return;
    }
    tzdata.initializeTimeZones();
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } catch (_) {
      // fall back to UTC offsets; scheduled times are absolute instants anyway
    }
    await plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('@drawable/ic_stat_taskmania'),
        linux: LinuxInitializationSettings(
            defaultActionName: 'Open', defaultIcon: AssetsLinuxIcon('assets/app_icon.png')),
      ),
      onDidReceiveNotificationResponse: background ? null : (r) => handleAction(r, repo: repo),
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );
    _ready = true;
    if (_desktop) {
      _desktopTick ??= Timer.periodic(const Duration(seconds: 15), (_) => _fireDue());
      return;
    }
    if (!background) {
      final launch = await plugin.getNotificationAppLaunchDetails();
      final p = launch?.notificationResponse?.payload;
      if (launch?.didNotificationLaunchApp == true && p != null) openTask.value = p;
    }
  }

  /// Desktop: show everything that has come due. After a suspend, reminders missed by less than
  /// 12 h are still shown, but only the latest one per task (no burst of nags).
  Future<void> _fireDue() async {
    final now = DateTime.now();
    final due = <String, PlannedNotification>{};
    for (final m in [_desktopPlan, _desktopSnoozed]) {
      for (final p in m.values.where((p) => !p.at.isAfter(now)).toList()) {
        m.remove(p.id);
        if (now.difference(p.at) > const Duration(hours: 12)) continue;
        final prev = due[p.taskId];
        if (prev == null || p.at.isAfter(prev.at)) due[p.taskId] = p;
      }
    }
    for (final p in due.values) {
      if (_noBus) {
        debugPrint('reminder due (no notification service): ${p.title}');
        continue;
      }
      try {
        await plugin.show(
          id: p.id,
          title: p.title,
          body: p.body,
          notificationDetails: _details(alert: p.alert),
          payload: p.taskId,
        );
      } catch (e) {
        debugPrint('desktop notification failed: $e');
      }
    }
  }

  /// Desktop: the next planned notification time (for diagnostics/tests).
  DateTime? get nextDesktopFire {
    final all = [..._desktopPlan.values, ..._desktopSnoozed.values]..sort((a, b) => a.at.compareTo(b.at));
    return all.isEmpty ? null : all.first.at;
  }

  Future<void> requestPermissions() async {
    final a = _android;
    if (a == null) return;
    await a.requestNotificationsPermission();
    final exact = await a.canScheduleExactNotifications() ?? true;
    if (!exact) await a.requestExactAlarmsPermission();
  }

  static const _keepAliveId = 7001;

  /// "Always running" mode: a low-priority persistent notification backed by a foreground
  /// service keeps the process (and its realtime Firestore listeners) alive.
  Future<void> startKeepAlive() async {
    final a = _android;
    if (a == null) return;
    try {
      await a.startForegroundService(
        id: _keepAliveId,
        title: 'Taskmania is running',
        body: 'Keeping your tasks and reminders in sync',
        notificationDetails: const AndroidNotificationDetails(
          'service',
          'Background service',
          channelDescription: 'Persistent notification while "Keep running" is on',
          importance: Importance.min,
          priority: Priority.min,
          ongoing: true,
          showWhen: false,
        ),
        foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeSpecialUse},
      );
    } catch (e) {
      debugPrint('foreground service failed: $e');
    }
  }

  Future<void> stopKeepAlive() async {
    try {
      await _android?.stopForegroundService();
    } catch (_) {}
  }

  Future<bool> canScheduleExact() async => await _android?.canScheduleExactNotifications() ?? true;

  // ------------------------------------------------------------------ actions

  Future<void> handleAction(NotificationResponse r, {Repository? repo}) async {
    final taskId = r.payload;
    if (taskId == null) return;
    if (r.actionId == null || r.actionId!.isEmpty) {
      openTask.value = taskId; // plain tap
      return;
    }
    var rp = repo;
    LocalStore? opened;
    if (rp == null) {
      final prefs = await SharedPreferences.getInstance();
      final uid = prefs.getString('lastUid');
      if (uid == null) return;
      opened = await LocalStore.open(uid);
      rp = Repository(opened, uid);
      await rp.load();
    }
    final t = rp.task(taskId);
    if (t != null) {
      if (r.actionId == _actDone) {
        await rp.completeTask(t);
        await cancelForTask(t.id);
        if (opened != null) {
          // app not running: refresh home-screen widgets and push the change soon
          await WidgetSync.publish(rp);
          await BackgroundJobs.initWorkmanager();
          await BackgroundJobs.requestSyncSoon();
        }
      } else if (r.actionId == _actSnooze) {
        await cancelForTask(t.id);
        await _schedule(PlannedNotification(_hash('${t.id}|snooze'), DateTime.now().add(const Duration(minutes: 10)),
            t.title, 'Snoozed reminder', t.id));
      }
    }
    await opened?.close();
  }

  Future<void> cancelForTask(String taskId) async {
    if (_desktop) {
      _desktopPlan.removeWhere((_, p) => p.taskId == taskId);
      _desktopSnoozed.removeWhere((_, p) => p.taskId == taskId);
      return;
    }
    final pending = await plugin.pendingNotificationRequests();
    for (final p in pending.where((p) => p.payload == taskId)) {
      await plugin.cancel(id: p.id);
    }
    // also clear currently shown ones for the same task (ids are deterministic)
    for (final kind in ['rem0', 'rem1', 'rem2', 'start', 'due', 'risk', 'riskNow', 'snooze']) {
      await plugin.cancel(id: _hash('$taskId|$kind'));
    }
  }

  // ------------------------------------------------------------------ scheduling

  /// Debounced full reschedule from the current repository state.
  void reschedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 1), rescheduleNow);
  }

  Future<void> rescheduleNow() async {
    final r = repo, s = settings;
    if (r == null || s == null || !_ready) return;
    final now = DateTime.now();
    final horizon = now.add(const Duration(days: 30));
    final planned = <PlannedNotification>[];

    for (final t in r.tasks.values) {
      if (!t.isOpen) continue;
      planned.addAll(planFor(t, s, now).where((p) => p.at.isAfter(now) && p.at.isBefore(horizon)));
      if (s.riskAlerts) await _immediateRiskAlert(t, now);
    }
    planned.sort((a, b) => a.at.compareTo(b.at));
    final keep = planned.take(400).toList(); // Android caps alarms at 500 per app

    if (_desktop) {
      _desktopPlan
        ..clear()
        ..addAll({for (final p in keep) p.id: p});
      return;
    }
    final pending = await plugin.pendingNotificationRequests();
    final wanted = {for (final p in keep) p.id};
    for (final p in pending) {
      if (!wanted.contains(p.id)) await plugin.cancel(id: p.id);
    }
    for (final p in keep) {
      await _schedule(p);
    }
  }

  /// All notifications a task should produce (public for tests / widgets).
  List<PlannedNotification> planFor(TaskItem t, AppSettings s, DateTime now) {
    final out = <PlannedNotification>[];
    DateTime? anchorTime(DateTime? d, bool allDay) {
      if (d == null) return null;
      return allDay ? DateTime(d.year, d.month, d.day, s.allDayReminderHour) : d;
    }

    final due = anchorTime(t.dueAt, t.isAllDay);
    final start = anchorTime(t.startAt, t.isAllDay && t.dueAt == null);
    final whenTxt = _whenText(t);

    // explicit reminders (or a default one at due time)
    final reminders = t.reminders.isNotEmpty
        ? t.reminders
        : [if (due != null) const Reminder(ReminderAnchor.due, 0)];
    final nag = t.nagEveryMin ?? (s.defaultNagMin > 0 ? s.defaultNagMin : null);
    var i = 0;
    for (final rem in reminders.take(3)) {
      final base = rem.anchor == ReminderAnchor.start ? (start ?? due) : due;
      if (base == null) continue;
      final at = base.add(Duration(minutes: rem.offsetMin));
      out.add(PlannedNotification(_hash('${t.id}|rem$i'), at, t.title, whenTxt, t.id));
      if (nag != null && nag > 0) {
        for (var k = 1; k <= 6; k++) {
          out.add(PlannedNotification(_hash('${t.id}|rem$i|nag$k'), at.add(Duration(minutes: nag * k)),
              '⏰ ${t.title}', 'Still pending · $whenTxt', t.id));
        }
      }
      i++;
    }

    // start approaching
    if (t.startAt != null && !t.isAllDay && s.startLeadMin > 0) {
      out.add(PlannedNotification(_hash('${t.id}|start'), t.startAt!.subtract(Duration(minutes: s.startLeadMin)),
          '▶ Starting soon: ${t.title}', 'Starts in ${formatMinutes(s.startLeadMin)}', t.id,
          alert: true));
    }

    // deadline approaching (skip if a reminder already fires at that moment)
    if (t.dueAt != null && !t.isAllDay && s.dueLeadMin > 0) {
      final at = t.dueAt!.subtract(Duration(minutes: s.dueLeadMin));
      if (!out.any((p) => p.at == at)) {
        out.add(PlannedNotification(_hash('${t.id}|due'), at, '⌛ Due soon: ${t.title}',
            'Due in ${formatMinutes(s.dueLeadMin)}', t.id,
            alert: true));
      }
    }

    // insufficient time: fire at the moment remaining effort no longer fits
    if (s.riskAlerts) {
      final warnAt = DeadlineRules.riskWarningAt(t);
      if (warnAt != null) {
        out.add(PlannedNotification(_hash('${t.id}|risk'), warnAt, '⚠ Running out of time: ${t.title}',
            '${formatMinutes(t.remainingEffortMinutes!)} of work left before the deadline', t.id,
            alert: true));
      }
    }
    return out;
  }

  /// If the task is already at risk right now, alert once per (task, due, remaining effort).
  Future<void> _immediateRiskAlert(TaskItem t, DateTime now) async {
    final risk = DeadlineRules.risk(t, now: now);
    if (risk != Risk.atRisk && risk != Risk.cannotFinish) return;
    final prefs = await SharedPreferences.getInstance();
    final key = 'riskShown:${t.id}:${t.dueAt?.millisecondsSinceEpoch}:${t.effortMinutes}';
    if (prefs.getBool(key) == true) return;
    await prefs.setBool(key, true);
    final left = t.dueAt!.difference(now).inMinutes;
    if (_noBus) return;
    await plugin.show(
      id: _hash('${t.id}|riskNow'),
      title: risk == Risk.cannotFinish
          ? '⛔ Not enough time: ${t.title}'
          : '⚠ Running out of time: ${t.title}',
      body: 'Needs ${formatMinutes(t.remainingEffortMinutes!)}, only ${formatMinutes(left)} left',
      notificationDetails: _details(alert: true),
      payload: t.id,
    );
  }

  Future<void> _schedule(PlannedNotification p) async {
    if (_desktop) {
      _desktopSnoozed[p.id] = p; // only snoozes come through here on desktop
      return;
    }
    final exact = await canScheduleExact();
    try {
      await plugin.zonedSchedule(
        id: p.id,
        scheduledDate: tz.TZDateTime.from(p.at, tz.local),
        notificationDetails: _details(alert: p.alert),
        androidScheduleMode:
            exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        title: p.title,
        body: p.body,
        payload: p.taskId,
      );
    } catch (e) {
      debugPrint('schedule failed: $e');
    }
  }

  NotificationDetails _details({required bool alert}) => NotificationDetails(
        android: AndroidNotificationDetails(
          alert ? 'alerts' : 'reminders',
          alert ? 'Deadline alerts' : 'Task reminders',
          channelDescription:
              alert ? 'Start/deadline approaching and running-out-of-time warnings' : 'Task reminders',
          importance: Importance.high,
          priority: Priority.high,
          category: alert ? AndroidNotificationCategory.event : AndroidNotificationCategory.reminder,
          actions: const [
            AndroidNotificationAction(_actDone, 'Done'),
            AndroidNotificationAction(_actSnooze, 'Snooze 10 min'),
          ],
        ),
        linux: LinuxNotificationDetails(
          urgency: alert ? LinuxNotificationUrgency.critical : LinuxNotificationUrgency.normal,
          defaultActionName: 'Open',
          actions: const [
            LinuxNotificationAction(key: _actDone, label: 'Done'),
            LinuxNotificationAction(key: _actSnooze, label: 'Snooze 10 min'),
          ],
        ),
      );

  static String _whenText(TaskItem t) {
    final d = t.dueAt;
    if (d == null) return 'Reminder';
    String two(int x) => x.toString().padLeft(2, '0');
    return t.isAllDay ? 'Due today' : 'Due at ${two(d.hour)}:${two(d.minute)}';
  }

  /// Stable 31-bit FNV-1a hash for notification ids.
  static int _hash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h & 0x7FFFFFFF;
  }
}
