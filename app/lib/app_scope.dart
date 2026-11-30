import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'background.dart';
import 'data/local_store.dart';
import 'services/widget_sync.dart';
import 'data/repository.dart';
import 'data/sync_engine.dart';
import 'services/calendar_sync.dart';
import 'services/notifications.dart';
import 'services/settings.dart';

/// Everything that lives for one signed-in user.
class Session {
  final User user;
  final LocalStore store;
  final Repository repo;
  final SyncEngine sync;
  Session._(this.user, this.store, this.repo, this.sync);

  static Future<Session> open(User user, AppSettings settings) async {
    final store = await LocalStore.open(user.uid);
    final repo = Repository(store, user.uid);
    final sync = SyncEngine(FirebaseFirestore.instance, repo);
    final notif = NotificationService.instance;
    repo.onLocalChange = sync.schedulePush;
    repo.onTasksChanged = () {
      notif.reschedule();
      WidgetSync.schedule(repo);
      CalendarSync.schedule(repo, settings);
    };
    notif.repo = repo;
    notif.settings = settings;
    settings.addListener(notif.reschedule);
    await settings.prefs.setString('lastUid', user.uid);
    await repo.load();
    await sync.start();
    notif.reschedule();
    await WidgetSync.publish(repo);
    await BackgroundJobs.registerPeriodic();
    CalendarSync.schedule(repo, settings);
    return Session._(user, store, repo, sync);
  }

  Future<void> close(AppSettings settings, {bool signedOut = false}) async {
    settings.removeListener(NotificationService.instance.reschedule);
    await sync.stop();
    // Don't leave this user's tasks in the phone calendar after signing out.
    if (signedOut) await CalendarSync.removeAll(repo);
    NotificationService.instance.repo = null;
    repo.dispose();
    await store.close();
  }
}

class AppScope extends InheritedWidget {
  final AppSettings settings;
  final Session session;
  const AppScope({super.key, required this.settings, required this.session, required super.child});

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;
  static Repository repoOf(BuildContext context) => of(context).session.repo;

  @override
  bool updateShouldNotify(AppScope old) => old.session != session || old.settings != settings;
}
