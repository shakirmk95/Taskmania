import 'package:firebase_auth/firebase_auth.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../services/notifications.dart';
import 'common.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool? _exact;

  @override
  void initState() {
    super.initState();
    NotificationService.instance.canScheduleExact().then((v) {
      if (mounted) setState(() => _exact = v);
    });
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
            items: [
              for (final o in options)
                DropdownMenuItem(value: o, child: Text(o == 0 ? 'Off' : '$o $unit')),
            ],
          ),
        );

    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(children: [
          ListTile(
            leading: const Icon(Icons.account_circle_outlined),
            title: Text(user.displayName ?? user.email ?? ''),
            subtitle: Text(user.email ?? ''),
          ),
          const Divider(),
          _header('Notifications'),
          ListTile(
            leading: const Icon(Icons.alarm),
            title: const Text('Exact alarms'),
            subtitle: Text(_exact == false
                ? 'Not allowed – reminders may be a few minutes late. Tap to allow.'
                : 'Allowed – reminders fire on time'),
            onTap: () async {
              await NotificationService.instance.requestPermissions();
              final v = await NotificationService.instance.canScheduleExact();
              setState(() => _exact = v);
            },
          ),
          minutesTile('startLeadMin', 'Start approaching', 'Alert before a task\'s start time', s.startLeadMin,
              [0, 5, 10, 15, 30, 60]),
          minutesTile('dueLeadMin', 'Deadline approaching', 'Alert before a task is due', s.dueLeadMin,
              [0, 15, 30, 60, 120, 240]),
          minutesTile('defaultNagMin', 'Repeat reminders', 'Re-notify every N minutes until done (default)',
              s.defaultNagMin, [0, 5, 10, 15, 30, 60]),
          minutesTile('allDayReminderHour', 'All-day reminder time', 'When to remind about all-day tasks',
              s.allDayReminderHour, [6, 7, 8, 9, 10, 12, 18], unit: ':00'),
          SwitchListTile(
            title: const Text('Running-out-of-time warnings'),
            subtitle: const Text('Warn when remaining effort no longer fits before the deadline'),
            value: s.riskAlerts,
            onChanged: (v) => s.setBool('riskAlerts', v),
          ),
          SwitchListTile(
            title: const Text('Keep running in background'),
            subtitle: const Text(
                'Shows a silent persistent notification so Android never stops Taskmania. '
                'Without it, sync still runs every ~15 min and reminders always fire.'),
            value: s.keepRunning,
            onChanged: (v) async {
              await s.setBool('keepRunning', v);
              v ? await NotificationService.instance.startKeepAlive() : await NotificationService.instance.stopKeepAlive();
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
              onTap: () => HomeWidget.requestPinWidget(qualifiedAndroidName: 'com.codecompany.taskmania.widgets.$cls'),
            ),
          const Divider(),
          _header('Eisenhower matrix'),
          minutesTile('urgentWithinHours', 'Urgent window', 'Tasks due within this time count as urgent',
              s.urgentWithinHours, [12, 24, 48, 72, 168], unit: 'h'),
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
              subtitle: Text(err == null ? 'Your tasks sync across all devices signed in to this account' : 'Last error: $err'),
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
                await FirebaseAuth.instance.signOut();
              }
            },
          ),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }

  Widget _header(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(t, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
      );
}
