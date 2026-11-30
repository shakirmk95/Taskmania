import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../backend/backend.dart';
import '../main.dart';
import '../services/notifications.dart';
import '../services/settings.dart';
import 'ipc.dart';
import 'shell.dart';
import 'sticky.dart';

/// Linux entry point.
///
///   taskmania                 open (or focus the running instance)
///   taskmania --hidden        start in the tray only (used by autostart)
///   taskmania --quick-add     open the quick-add sheet
///   taskmania --sticky=today  open a sticky note (today | agenda | quickadd)
///   taskmania --quit          stop the running instance
Future<void> desktopMain(List<String> args) async {
  String? opt(String name) =>
      args.where((a) => a.startsWith('--$name=')).map((a) => a.substring(name.length + 3)).firstOrNull;

  final sticky = StickyKind.parse(opt('sticky') ?? '');
  final parent = int.tryParse(opt('parent') ?? '');
  if (sticky != null && parent != null) return runSticky(sticky, parentPid: parent);

  // Forward to an already running instance.
  final (cmd, arg) = args.contains('--quit')
      ? ('quit', '')
      : args.contains('--quick-add')
          ? ('link', 'taskmania://add')
          : sticky != null
              ? ('sticky', sticky.name)
              : args.contains('--hidden')
                  ? ('ping', '')
                  : ('show', '');
  if (await DesktopIpc.send(cmd, arg)) exit(0);
  if (cmd == 'quit') exit(0);

  await Backend.init();
  final settings = await AppSettings.load();
  final shell = DesktopShell.instance;
  if (!await shell.ipc.listen(shell.handleCommand)) exit(0); // lost a start-up race
  await NotificationService.instance.init();
  // Clicking a notification brings the window back from the tray.
  NotificationService.instance.openTask.addListener(() {
    if (NotificationService.instance.openTask.value != null) shell.showWindow();
  });

  runApp(TaskmaniaApp(settings: settings));
  await shell.start(hidden: args.contains('--hidden'), prefs: settings.prefs);
  if (cmd == 'link') shell.handleCommand(cmd, arg);
  if (cmd == 'sticky') shell.handleCommand(cmd, arg);
}
