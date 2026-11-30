import 'dart:io';

import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../backend/backend.dart';
import '../desktop/shell.dart';
import '../services/battery.dart';
import '../services/calendar_sync.dart';
import '../services/notifications.dart';
import 'common.dart';
import 'delete_account.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool? _exact;
  static bool get _android => Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (_android) {
      NotificationService.instance.canScheduleExact().then((v) {
        if (mounted) setState(() => _exact = v);
      });
      _checkBattery();
    }
  }

  bool? _battery;
  Future<void> _checkBattery() async {
    final v = await BatteryOptimization.isExempt();
    if (mounted) setState(() => _battery = v);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.settings;
    final user = scope.session.user;

    Widget minutesTile(String key, String title, String sub, int value, List<int> options, {String unit = 'min'}) =>
        ListTile(
          title: Text(title),
          subtitle: Text(sub),
          trailing: DropdownButton<int>(
            value: options.contains(value) ? value : options.first,
            onChanged: (v) => s.setInt(key, v!),
            items: [for (final o in options) DropdownMenuItem(value: o, child: Text(o == 0 ? 'Off' : '$o $unit'))],
          ),
        );

    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          children: [
            ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(user.displayName ?? user.email ?? ''),
              subtitle: Text(user.email ?? ''),
            ),
            const Divider(),
            _header('Notifications'),
            if (_android)
              ListTile(
                leading: const Icon(Icons.alarm),
                title: const Text('Exact alarms'),
                subtitle: Text(
                  _exact == false
                      ? 'Not allowed – reminders may be a few minutes late. Tap to allow.'
                      : 'Allowed – reminders fire on time',
                ),
                onTap: () async {
                  await NotificationService.instance.requestPermissions();
                  final v = await NotificationService.instance.canScheduleExact();
                  setState(() => _exact = v);
                },
              ),
            minutesTile('startLeadMin', 'Start approaching', 'Alert before a task\'s start time', s.startLeadMin, [
              0,
              5,
              10,
              15,
              30,
              60,
            ]),
            minutesTile('dueLeadMin', 'Deadline approaching', 'Alert before a task is due', s.dueLeadMin, [
              0,
              15,
              30,
              60,
              120,
              240,
            ]),
            minutesTile(
              'defaultNagMin',
              'Repeat reminders',
              'Re-notify every N minutes until done (default)',
              s.defaultNagMin,
              [0, 5, 10, 15, 30, 60],
            ),
            minutesTile(
              'allDayReminderHour',
              'All-day reminder time',
              'When to remind about all-day tasks',
              s.allDayReminderHour,
              [6, 7, 8, 9, 10, 12, 18],
              unit: ':00',
            ),
            SwitchListTile(
              title: const Text('Running-out-of-time warnings'),
              subtitle: const Text('Warn when remaining effort no longer fits before the deadline'),
              value: s.riskAlerts,
              onChanged: (v) => s.setBool('riskAlerts', v),
            ),
            if (_android) ...[
              ListTile(
                leading: const Icon(Icons.battery_charging_full),
                title: const Text('Run in background'),
                subtitle: Text(
                  _battery == false
                      ? 'Battery optimisation may pause Taskmania, so sync and widgets lag. Tap to allow.\n'
                          '${BatteryOptimization.samsungHint}'
                      : 'Allowed – Android will not pause Taskmania.\n${BatteryOptimization.samsungHint}',
                ),
                isThreeLine: true,
                onTap: () async {
                  await BatteryOptimization.request();
                  await _checkBattery();
                },
              ),
              SwitchListTile(
                title: const Text('Keep running in background'),
                subtitle: const Text(
                  'Shows a silent persistent notification so Android never stops Taskmania. '
                  'Without it, sync still runs every ~15 min and reminders always fire.',
                ),
                value: s.keepRunning,
                onChanged: (v) async {
                  await s.setBool('keepRunning', v);
                  v
                      ? await NotificationService.instance.startKeepAlive()
                      : await NotificationService.instance.stopKeepAlive();
                },
              ),
              const Divider(),
              _header('Home-screen widgets'),
              for (final (name, cls, icon) in const [
                ('Quick add (type or speak)', 'QuickAddWidgetProvider', Icons.edit_note),
                ('Today\'s tasks', 'TodayWidgetProvider', Icons.today),
                ('Upcoming tasks with dates', 'AgendaWidgetProvider', Icons.view_agenda_outlined),
              ])
                ListTile(
                  leading: Icon(icon),
                  title: Text(name),
                  trailing: const Icon(Icons.add_to_home_screen),
                  onTap: () =>
                      HomeWidget.requestPinWidget(qualifiedAndroidName: 'com.codecompany.taskmania.widgets.$cls'),
                ),
            ],
            if (DesktopShell.isDesktop) ...[const Divider(), _header('Desktop'), const _DesktopSection()],
            if (CalendarSync.supported) ...[const Divider(), _header('Phone calendar'), const _PhoneCalendarSection()],
            const Divider(),
            _header('Eisenhower matrix'),
            minutesTile(
              'urgentWithinHours',
              'Urgent window',
              'Tasks due within this time count as urgent',
              s.urgentWithinHours,
              [12, 24, 48, 72, 168],
              unit: 'h',
            ),
            const Divider(),
            _header('Appearance'),
            ListTile(
              title: const Text('Theme'),
              trailing: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'system', label: Text('Auto')),
                  ButtonSegment(value: 'light', label: Text('Light')),
                  ButtonSegment(value: 'dark', label: Text('Dark')),
                ],
                selected: {s.themeMode},
                onSelectionChanged: (v) => s.setString('themeMode', v.first),
              ),
            ),
            const Divider(),
            _header('Sync'),
            ValueListenableBuilder(
              valueListenable: scope.session.sync.lastError,
              builder: (c, err, _) => ListTile(
                leading: const Icon(Icons.cloud_sync_outlined),
                title: const Text('Sync now'),
                subtitle: Text(
                  err == null ? 'Your tasks sync across all devices signed in to this account' : 'Last error: $err',
                ),
                onTap: () {
                  scope.session.sync.schedulePush(immediate: true);
                  toast(context, 'Syncing…');
                },
              ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: () async {
                if (await confirm(context, 'Sign out?', ok: 'Sign out')) {
                  if (context.mounted) Navigator.popUntil(context, (r) => r.isFirst);
                  await Backend.auth.signOut();
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_forever_outlined, color: Theme.of(context).colorScheme.error),
              title: Text('Delete account', style: TextStyle(color: Theme.of(context).colorScheme.error)),
              subtitle: const Text('Permanently delete your account and all its data'),
              onTap: () => showDeleteAccountDialog(context),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _header(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(
      t,
      style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
    ),
  );
}

/// Phone calendar (Android CalendarContract): covers Samsung Calendar and every account on the phone.
class _PhoneCalendarSection extends StatefulWidget {
  const _PhoneCalendarSection();
  @override
  State<_PhoneCalendarSection> createState() => _PhoneCalendarSectionState();
}

class _PhoneCalendarSectionState extends State<_PhoneCalendarSection> {
  List<DeviceCalendar> _cals = const [];
  bool _granted = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final g = await CalendarSync.hasPermission();
    final cals = g ? await CalendarSync.calendars() : const <DeviceCalendar>[];
    if (mounted) {
      setState(() {
        _granted = g;
        _cals = cals;
      });
    }
  }

  Future<bool> _ensurePermission() async {
    if (_granted) return true;
    final ok = await CalendarSync.requestPermission();
    await _refresh();
    if (!ok && mounted) toast(context, 'Calendar permission is needed for this');
    return ok;
  }

  bool _isOwn(DeviceCalendar c) => c.accountType == 'LOCAL' && c.account == 'Taskmania';

  String _label(DeviceCalendar c) => c.account.isEmpty || c.account == c.name ? c.name : '${c.name} (${c.account})';

  Future<void> _export(Future<void> Function() change) async {
    final scope = AppScope.of(context);
    setState(() => _busy = true);
    try {
      await change();
      await CalendarSync.export(scope.session.repo, scope.settings);
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTarget() async {
    final s = AppScope.of(context).settings;
    final writable = _cals.where((c) => c.writable && !_isOwn(c)).toList();
    final picked = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Add tasks to'),
        children: [
          RadioGroup<int>(
            groupValue: s.calExportId,
            onChanged: (v) => Navigator.pop(c, v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const RadioListTile<int>(
                  value: CalendarSync.taskmaniaCalendarId,
                  title: Text('Taskmania'),
                  subtitle: Text('A separate calendar on this phone only'),
                ),
                for (final cal in writable)
                  RadioListTile<int>(
                    value: cal.id,
                    secondary: CircleAvatar(radius: 6, backgroundColor: Color(cal.color)),
                    title: Text(cal.name),
                    subtitle: Text(cal.account),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked != null && picked != s.calExportId) {
      await _export(() => s.setInt('calExportId', picked));
    }
  }

  Future<void> _pickShown() async {
    final s = AppScope.of(context).settings;
    final chosen = s.calShowIds.toSet();
    final cals = _cals.where((c) => !_isOwn(c)).toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Show events from'),
          contentPadding: const EdgeInsets.only(top: 12),
          content: SizedBox(
            width: double.maxFinite,
            child: cals.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Text('No calendars on this phone'))
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final cal in cals)
                        CheckboxListTile(
                          value: chosen.contains(cal.id),
                          onChanged: (v) => set(() => v! ? chosen.add(cal.id) : chosen.remove(cal.id)),
                          secondary: CircleAvatar(radius: 6, backgroundColor: Color(cal.color)),
                          title: Text(cal.name),
                          subtitle: Text(cal.account),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok == true) await s.setCalShowIds(chosen.toList());
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.settings;
    final target = s.calExportId == CalendarSync.taskmaniaCalendarId
        ? 'Taskmania (this phone only)'
        : _cals.where((c) => c.id == s.calExportId).map(_label).firstOrNull ?? 'Taskmania (this phone only)';
    final shown = _cals.where((c) => s.calShowIds.contains(c.id)).map((c) => c.name).toList();
    return Column(
      children: [
        SwitchListTile(
          secondary: _busy
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.event_available_outlined),
          title: const Text('Add dated tasks to the phone calendar'),
          subtitle: const Text(
            'Works with Samsung Calendar and any account on this phone. '
            'Completed or deleted tasks are removed from the calendar.',
          ),
          value: s.calExport,
          onChanged: _busy
              ? null
              : (v) async {
                  if (v && !await _ensurePermission()) return;
                  await _export(() => s.setBool('calExport', v));
                },
        ),
        if (s.calExport)
          ListTile(
            leading: const SizedBox(width: 24),
            title: const Text('Calendar for tasks'),
            subtitle: Text(target),
            onTap: _busy ? null : _pickTarget,
          ),
        ListTile(
          leading: const Icon(Icons.calendar_month_outlined),
          title: const Text('Show calendar events'),
          subtitle: Text(
            !_granted
                ? 'Show your phone calendar\'s events in Today and Timeline'
                : shown.isEmpty
                ? 'None selected'
                : shown.join(', '),
          ),
          onTap: () async {
            if (await _ensurePermission()) await _pickShown();
          },
        ),
      ],
    );
  }
}

/// Linux: tray behaviour, autostart and the sticky-note windows.
class _DesktopSection extends StatefulWidget {
  const _DesktopSection();
  @override
  State<_DesktopSection> createState() => _DesktopSectionState();
}

class _DesktopSectionState extends State<_DesktopSection> {
  final shell = DesktopShell.instance;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SwitchListTile(
        secondary: const Icon(Icons.login),
        title: const Text('Start at login'),
        subtitle: const Text('Starts hidden in the tray, so reminders and sync keep running'),
        value: shell.startAtLogin,
        onChanged: (v) async {
          await shell.setStartAtLogin(v);
          setState(() {});
        },
      ),
      SwitchListTile(
        secondary: const Icon(Icons.close_fullscreen),
        title: const Text('Closing the window keeps Taskmania in the tray'),
        subtitle: const Text('Quit from the tray menu to stop it completely'),
        value: shell.closeToTray,
        onChanged: (v) async {
          await shell.setCloseToTray(v);
          setState(() {});
        },
      ),
      for (final (kind, icon, text) in const [
        (StickyKind.quickadd, Icons.edit_note, 'Sticky note: Quick add'),
        (StickyKind.today, Icons.today, 'Sticky note: Today'),
        (StickyKind.agenda, Icons.view_agenda_outlined, 'Sticky note: Upcoming (date and time per line)'),
      ])
        ListTile(
          leading: Icon(icon),
          title: Text(text),
          subtitle: const Text('A small window on your desktop. Drag the header to move it; pin to keep on top.'),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => shell.openSticky(kind),
        ),
    ],
  );
}
