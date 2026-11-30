import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../data/repository.dart';
import '../domain/models.dart';

/// Publishes a compact snapshot of upcoming tasks for the native Android home-screen widgets.
/// The Kotlin side (android/.../widgets) decides what is "today" at render time so the
/// widgets stay correct across midnight even when the app is not running.
class WidgetSync {
  static const _providers = [
    'com.codecompany.taskmania.widgets.TodayWidgetProvider',
    'com.codecompany.taskmania.widgets.AgendaWidgetProvider',
    'com.codecompany.taskmania.widgets.QuickAddWidgetProvider',
  ];

  static Timer? _debounce;

  /// Debounced [publish] for frequent changes in the running app.
  static void schedule(Repository repo) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => publish(repo));
  }

  /// Desktop: called instead of updating Android widgets (refreshes the sticky windows).
  static VoidCallback? desktopHook;

  /// Desktop: taskmania:// links from the tray menu, sticky windows and second launches.
  static final desktopLinks = StreamController<Uri?>.broadcast();

  static Future<void> publish(Repository repo) async {
    if (!Platform.isAndroid) {
      desktopHook?.call();
      return;
    }
    try {
      final now = DateTime.now();
      final horizon = DateTime(now.year, now.month, now.day + 31);
      final items = repo.tasks.values.where((t) {
        if (!t.isOpen) return false;
        final d = t.dueAt ?? t.startAt;
        return d != null && d.isBefore(horizon);
      }).toList()
        ..sort((a, b) => (a.dueAt ?? a.startAt!).compareTo(b.dueAt ?? b.startAt!));

      final json = jsonEncode([
        for (final t in items.take(150))
          {
            'id': t.id,
            't': t.title,
            'd': t.dueAt?.millisecondsSinceEpoch ?? 0,
            's': t.startAt?.millisecondsSinceEpoch ?? 0,
            'a': t.isAllDay,
            'p': t.priority,
            'c': t.listId == null ? 0 : (repo.lists[t.listId]?.color ?? 0),
            'r': t.rrule != null,
          }
      ]);
      await HomeWidget.saveWidgetData<String>('tasks_json', json);
      await HomeWidget.saveWidgetData<bool>('signed_in', true);
      await HomeWidget.saveWidgetData<int>('published_at', nowMs());
      await refresh();
    } catch (e) {
      debugPrint('widget publish failed: $e');
    }
  }

  static Future<void> signedOut() async {
    if (!Platform.isAndroid) return;
    await HomeWidget.saveWidgetData<String>('tasks_json', '[]');
    await HomeWidget.saveWidgetData<bool>('signed_in', false);
    await refresh();
  }

  static Future<void> refresh() async {
    for (final p in _providers) {
      await HomeWidget.updateWidget(qualifiedAndroidName: p);
    }
  }
}
