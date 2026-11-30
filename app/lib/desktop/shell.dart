import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
// The pre-nativeapi APIs of tray_manager/window_manager (stable bridges in 0.7/0.9).
// ignore_for_file: deprecated_member_use
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';

import '../services/widget_sync.dart';
import 'ipc.dart';

/// Sticky-note windows: the desktop counterpart of the Android home-screen widgets.
enum StickyKind {
  quickadd('Quick add'),
  today('Today'),
  agenda('Upcoming');

  final String label;
  const StickyKind(this.label);
  static StickyKind? parse(String s) => StickyKind.values.where((k) => k.name == s).firstOrNull;
}

/// The Linux "daemon": owns the tray icon, the main window's hide-to-tray behaviour,
/// the sticky-note child processes and the autostart entry.
class DesktopShell with TrayListener, WindowListener {
  DesktopShell._();
  static final instance = DesktopShell._();

  static bool get isDesktop => !kIsWeb && Platform.isLinux;

  final ipc = DesktopIpc();
  final Map<StickyKind, Process> _stickies = {};
  late SharedPreferences _prefs;
  bool _quitting = false;

  bool get closeToTray => _prefs.getBool('closeToTray') ?? true;
  bool get startAtLogin => _prefs.getBool('startAtLogin') ?? true;

  Future<void> start({required bool hidden, required SharedPreferences prefs}) async {
    _prefs = prefs;
    await windowManager.ensureInitialized();
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(size: Size(1100, 760), minimumSize: Size(420, 560), center: true, title: 'Taskmania'),
      () async {
        if (!hidden) {
          await windowManager.show();
          await windowManager.focus();
        }
      },
    );
    await _initTray();
    // First run: register autostart so reminders keep working after a reboot.
    if (prefs.getBool('startAtLogin') == null) await setStartAtLogin(true);
    for (final k in openStickies) {
      unawaited(openSticky(k));
    }
  }

  // ------------------------------------------------------------------ IPC commands

  void handleCommand(String cmd, String arg) {
    switch (cmd) {
      case 'show':
        showWindow();
      case 'quit':
        quit();
      case 'reload':
        WidgetSync.desktopLinks.add(Uri.parse('taskmania://reload'));
      case 'link':
        showWindow();
        WidgetSync.desktopLinks.add(Uri.tryParse(arg));
      case 'sticky':
        final k = StickyKind.parse(arg);
        if (k != null) openSticky(k);
    }
  }

  Future<void> showWindow() async {
    await windowManager.show();
    await windowManager.restore();
    await windowManager.focus();
  }

  Future<void> quit() async {
    _quitting = true;
    for (final proc in _stickies.values) {
      proc.kill();
    }
    await ipc.close();
    await trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
    exit(0);
  }

  // ------------------------------------------------------------------ window

  @override
  void onWindowClose() async {
    if (_quitting) return;
    if (closeToTray) {
      await windowManager.hide(); // keep running: reminders, sync and sticky notes stay alive
    } else {
      await quit();
    }
  }

  // ------------------------------------------------------------------ tray

  Future<void> _initTray() async {
    try {
      trayManager.addListener(this);
      await trayManager.setIcon('assets/tray_icon.png');
      await trayManager.setToolTip('Taskmania');
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(key: 'open', label: 'Open Taskmania'),
        MenuItem(key: 'add', label: 'Add task…'),
        MenuItem.separator(),
        for (final k in StickyKind.values) MenuItem(key: 'sticky:${k.name}', label: 'Sticky note: ${k.label}'),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: 'Quit'),
      ]));
    } catch (e) {
      debugPrint('tray unavailable: $e'); // e.g. no StatusNotifier host; the app still works
    }
  }

  @override
  void onTrayIconMouseDown() => showWindow();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key ?? '';
    if (key == 'open') showWindow();
    if (key == 'add') handleCommand('link', 'taskmania://add');
    if (key == 'quit') quit();
    if (key.startsWith('sticky:')) handleCommand('sticky', key.substring(7));
  }

  // ------------------------------------------------------------------ sticky notes

  List<StickyKind> get openStickies =>
      (_prefs.getStringList('stickyOpen') ?? const []).map(StickyKind.parse).whereType<StickyKind>().toList();

  Future<void> _openWrites = Future.value();

  /// Serialised: several stickies opening at once must not overwrite each other's entry.
  Future<void> _setOpen(StickyKind k, bool open) => _openWrites = _openWrites.then((_) async {
        final s = openStickies.toSet();
        open ? s.add(k) : s.remove(k);
        await _prefs.setStringList('stickyOpen', s.map((e) => e.name).toList());
      });

  /// Each sticky note is a small separate window process sharing the local database.
  Future<void> openSticky(StickyKind k) async {
    if (_stickies.containsKey(k)) return;
    await _setOpen(k, true);
    final env = <String, String>{};
    // Always-on-top and window positions only work under X11 (XWayland on Wayland desktops).
    if ((Platform.environment['DISPLAY'] ?? '').isNotEmpty) env['GDK_BACKEND'] = 'x11';
    try {
      final proc = await Process.start(
        Platform.resolvedExecutable,
        ['--sticky=${k.name}', '--parent=$pid'],
        environment: env,
      );
      _stickies[k] = proc;
      proc.stdout.drain<void>();
      proc.stderr.drain<void>();
      unawaited(proc.exitCode.then((code) async {
        _stickies.remove(k);
        // closed by the user (exit 0) -> don't reopen next time
        if (code == 0 && !_quitting) await _setOpen(k, false);
      }));
    } catch (e) {
      debugPrint('sticky ${k.name} failed: $e');
    }
  }

  bool isStickyOpen(StickyKind k) => _stickies.containsKey(k);

  // ------------------------------------------------------------------ autostart

  static File get _autostartFile {
    final cfg = Platform.environment['XDG_CONFIG_HOME'] ?? p.join(Platform.environment['HOME'] ?? '', '.config');
    return File(p.join(cfg, 'autostart', 'taskmania.desktop'));
  }

  Future<void> setStartAtLogin(bool on) async {
    await _prefs.setBool('startAtLogin', on);
    final f = _autostartFile;
    try {
      if (on) {
        await f.parent.create(recursive: true);
        await f.writeAsString('[Desktop Entry]\n'
            'Type=Application\n'
            'Name=Taskmania\n'
            'Comment=Tasks, reminders and sticky notes\n'
            'Exec="${Platform.resolvedExecutable}" --hidden\n'
            'Icon=taskmania\n'
            'X-GNOME-Autostart-enabled=true\n'
            'Terminal=false\n');
      } else if (await f.exists()) {
        await f.delete();
      }
    } catch (e) {
      debugPrint('autostart update failed: $e');
    }
  }

  Future<void> setCloseToTray(bool on) => _prefs.setBool('closeToTray', on);
}
