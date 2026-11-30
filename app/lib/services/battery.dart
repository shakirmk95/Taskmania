import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'settings.dart';

/// Android battery optimisation ("Doze" and OEM app killers such as Samsung's sleeping apps).
/// Exempting Taskmania keeps the 15-minute background sync and the "Keep running" service
/// alive; alarms for reminders fire either way.
class BatteryOptimization {
  static bool get supported => Platform.isAndroid;

  /// True when Taskmania is exempt (always true off Android).
  static Future<bool> isExempt() async {
    if (!supported) return true;
    try {
      return await Permission.ignoreBatteryOptimizations.isGranted;
    } catch (_) {
      return true;
    }
  }

  /// Shows the system "Let app always run in background?" dialog.
  static Future<bool> request() async {
    if (!supported) return true;
    try {
      return (await Permission.ignoreBatteryOptimizations.request()).isGranted;
    } catch (_) {
      return false;
    }
  }

  static const samsungHint =
      'On Samsung phones also check Settings → Battery → Background usage limits, and make sure '
      'Taskmania is not in "Sleeping apps" or "Deep sleeping apps".';

  /// Asks once per install, after sign-in, when Taskmania is not exempt yet.
  static Future<void> promptOnce(BuildContext context, AppSettings settings) async {
    if (!supported || settings.askedBattery) return;
    await settings.setBool('askedBattery', true);
    if (await isExempt() || !context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.battery_alert_outlined),
        title: const Text('Keep Taskmania running'),
        content: const Text(
          'Android may pause Taskmania in the background to save battery. Then tasks sync less '
          'often and widgets update late.\n\nAllow it to run in the background? You can change '
          'this later in Settings.\n\n$samsungHint',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Allow')),
        ],
      ),
    );
    if (ok == true) await request();
  }
}
