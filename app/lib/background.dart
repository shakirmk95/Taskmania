import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'data/local_store.dart';
import 'data/repository.dart';
import 'data/sync_engine.dart';
import 'firebase_options.dart';
import 'services/calendar_sync.dart';
import 'services/notifications.dart';
import 'services/settings.dart';
import 'services/widget_sync.dart';

const _periodicName = 'taskmania-periodic-sync';
const _oneOffName = 'taskmania-sync-now';
const _syncTask = 'sync';

/// WorkManager entry point: runs in its own isolate roughly every 15 minutes (and on demand),
/// even when the app has been swiped away. Keeps data, reminders and widgets fresh.
@pragma('vm:entry-point')
void workmanagerDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      await BackgroundJobs.syncEverything();
    } catch (e, st) {
      debugPrint('background sync failed: $e\n$st');
    }
    return true;
  });
}

/// home_widget interactivity callback: checkbox taps on the Today/Agenda widgets
/// arrive here as `taskmania://complete?id=...` without opening the app.
@pragma('vm:entry-point')
Future<void> widgetInteraction(Uri? uri) async {
  if (uri == null) return;
  WidgetsFlutterBinding.ensureInitialized();
  if (uri.host == 'complete') {
    final id = uri.queryParameters['id'];
    if (id == null) return;
    await BackgroundJobs.withLocalRepo((repo) async {
      final t = repo.task(id);
      if (t == null || !t.isOpen) return;
      await repo.completeTask(t);
      await WidgetSync.publish(repo);
      final n = NotificationService.instance;
      await n.init(background: true);
      await n.cancelForTask(id);
      final settings = await AppSettings.load();
      n.repo = repo;
      n.settings = settings;
      await n.rescheduleNow();
      n.repo = null;
      await CalendarSync.export(repo, settings);
    });
    await BackgroundJobs.requestSyncSoon();
  }
}

class BackgroundJobs {
  /// Opens the last signed-in user's local database without Firebase.
  static Future<bool> withLocalRepo(Future<void> Function(Repository repo) body) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final uid = prefs.getString('lastUid');
    if (uid == null) return false;
    final store = await LocalStore.open(uid);
    try {
      final repo = Repository(store, uid);
      await repo.load();
      await body(repo);
      return true;
    } finally {
      await store.close();
    }
  }

  static Future<void> initWorkmanager() async {
    try {
      await Workmanager().initialize(workmanagerDispatcher);
    } catch (e) {
      debugPrint('workmanager init failed: $e');
    }
  }

  static Future<void> registerPeriodic() async {
    try {
      await Workmanager().registerPeriodicTask(
        _periodicName,
        _syncTask,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.notRequired),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (e) {
      debugPrint('register periodic failed: $e');
    }
  }

  static Future<void> cancelAll() async {
    try {
      await Workmanager().cancelAll();
    } catch (_) {}
  }

  /// Push changes made outside the main app (widgets, quick-add window) as soon as possible.
  static Future<void> requestSyncSoon() async {
    try {
      await Workmanager().registerOneOffTask(
        _oneOffName,
        _syncTask,
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.replace,
      );
    } catch (e) {
      debugPrint('one-off sync request failed: $e');
    }
  }

  /// Full background cycle: Firestore sync, reminders, widgets.
  static Future<void> syncEverything() async {
    WidgetsFlutterBinding.ensureInitialized();
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: FirebaseConfig.android);
    }
    final user = FirebaseAuth.instance.currentUser ??
        await FirebaseAuth.instance
            .authStateChanges()
            .first
            .timeout(const Duration(seconds: 10), onTimeout: () => null);
    await withLocalRepo((repo) async {
      if (user != null && user.uid == repo.uid && user.emailVerified) {
        final sync = SyncEngine(FirebaseFirestore.instance, repo);
        try {
          await sync.syncOnce();
        } catch (e) {
          debugPrint('syncOnce failed: $e');
        }
      }
      final n = NotificationService.instance;
      await n.init(background: true);
      final settings = await AppSettings.load();
      n.repo = repo;
      n.settings = settings;
      await n.rescheduleNow();
      n.repo = null;
      await WidgetSync.publish(repo);
      await CalendarSync.export(repo, settings);
    });
  }
}
