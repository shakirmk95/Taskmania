import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:taskmania_calendar/taskmania_calendar.dart';

import '../data/repository.dart';
import '../domain/calendar_export.dart';
import 'settings.dart';

export 'package:taskmania_calendar/taskmania_calendar.dart' show CalendarEvent, DeviceCalendar;

/// Phone calendar integration (Android CalendarContract):
///  * export: open tasks with a date are mirrored as events into one chosen calendar
///    (by default a phone-only "Taskmania" calendar, so nothing leaks into cloud accounts);
///  * import: events from the calendars the user picks are shown read-only in Today and Timeline.
///
/// The task→event id map is device-specific, so it lives in the local DB meta table, not in Firestore.
class CalendarSync {
  static const taskmaniaCalendarId = -1;
  static const _metaKey = 'calendarMap';

  static bool get supported => !kIsWeb && Platform.isAndroid;

  static Future<bool> hasPermission() async => supported && await Permission.calendarFullAccess.isGranted;

  static Future<bool> requestPermission() async =>
      supported && (await Permission.calendarFullAccess.request()).isGranted;

  /// Bumped after every export so views showing events can refresh.
  static final changes = ValueNotifier<int>(0);

  static Timer? _debounce;
  static Future<void> _chain = Future.value();

  static void schedule(Repository repo, AppSettings settings) {
    if (!supported || !settings.calExport) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () => export(repo, settings));
  }

  /// Serialised so overlapping triggers never create duplicate events.
  static Future<void> export(Repository repo, AppSettings settings) {
    final next = _chain.then((_) => _export(repo, settings)).catchError((Object e) {
      debugPrint('calendar export failed: $e');
    });
    _chain = next;
    return next;
  }

  static Future<Map<String, dynamic>> _loadMap(Repository repo) async {
    final raw = await repo.store.meta(_metaKey);
    if (raw == null) return {};
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  static Future<void> _saveMap(Repository repo, Map<String, dynamic> map) =>
      repo.store.setMeta(_metaKey, jsonEncode(map));

  static Future<int> _targetCalendar(AppSettings s) async {
    final id = s.calExportId;
    if (id != taskmaniaCalendarId) {
      final cals = await TaskmaniaCalendar.calendars();
      if (cals.any((c) => c.id == id && c.writable)) return id;
    }
    return TaskmaniaCalendar.ensureLocalCalendar(name: 'Taskmania', account: 'Taskmania', color: 0xFF3F7FE0);
  }

  static Future<void> _export(Repository repo, AppSettings settings) async {
    if (!supported || !await hasPermission()) return;
    final map = await _loadMap(repo);
    if (!settings.calExport) {
      if (map.isNotEmpty) await _removeAll(repo, map);
      return;
    }
    final calId = await _targetCalendar(settings);
    var changed = false;
    final seen = <String>{};

    // Two-way: notice edits and deletions made to our events in a calendar app first.
    final ids = [
      for (final v in map.values)
        if ((v as Map)['e'] != null) (v['e'] as num).toInt(),
    ];
    final stored = await TaskmaniaCalendar.getEvents(ids);
    for (final entry in map.entries.toList()) {
      final prev = entry.value as Map;
      final eventId = (prev['e'] as num?)?.toInt();
      final t = repo.tasks[entry.key];
      if (eventId == null || t == null) continue;
      final cur = stored[eventId];
      if (cur == null) {
        // Deleted in the calendar app: leave the task alone and don't put the event back
        // until the task itself changes.
        map[entry.key] = {'e': null, 'c': prev['c'], 'h': prev['h'], 'x': 1};
        changed = true;
        continue;
      }
      final written = EventSpec.fromHash(prev['h'] as String?);
      if (written == null || !written.differsFrom(cur.title, cur.start, cur.end, cur.allDay)) continue;
      // Only take the calendar's version if the task has not changed since we wrote the event;
      // otherwise the task wins and the event is rewritten below.
      if (CalendarExport.specFor(t)?.hash(prev['c'] as int? ?? calId) != prev['h']) continue;
      final edited = t.copy();
      if (CalendarExport.applyEdit(edited, written, cur.title, cur.start, cur.end, cur.allDay)) {
        await repo.saveTask(edited);
        debugPrint('calendar: took edit of "${edited.title}" from the calendar');
      }
    }

    for (final t in repo.tasks.values) {
      final spec = CalendarExport.specFor(t);
      if (spec == null) continue;
      seen.add(t.id);
      final prev = map[t.id] as Map?;
      final hash = spec.hash(calId);
      if (prev != null && prev['h'] == hash) continue;
      int? eventId = (prev?['e'] as num?)?.toInt();
      if (eventId != null && prev?['c'] != calId) {
        // Moved to another calendar: drop the old copy.
        await TaskmaniaCalendar.deleteEvent(eventId);
        eventId = null;
      }
      eventId = await TaskmaniaCalendar.upsertEvent(
        eventId: eventId,
        calendarId: calId,
        title: spec.title,
        description: spec.description,
        start: spec.start,
        end: spec.end,
        allDay: spec.allDay,
      );
      map[t.id] = {'e': eventId, 'c': calId, 'h': hash};
      changed = true;
    }

    for (final id in map.keys.where((k) => !seen.contains(k)).toList()) {
      final e = (map[id] as Map)['e'] as num?;
      if (e != null) await TaskmaniaCalendar.deleteEvent(e.toInt());
      map.remove(id);
      changed = true;
    }
    if (changed) {
      await _saveMap(repo, map);
      changes.value++;
    }
  }

  /// Removes every event Taskmania created on this phone for [repo]'s user.
  static Future<void> removeAll(Repository repo) async {
    if (!supported) return;
    await _chain;
    try {
      final map = await _loadMap(repo);
      if (map.isNotEmpty && await hasPermission()) await _removeAll(repo, map);
    } catch (e) {
      debugPrint('calendar cleanup failed: $e');
    }
  }

  static Future<void> _removeAll(Repository repo, Map<String, dynamic> map) async {
    for (final v in map.values) {
      final e = (v as Map)['e'] as num?;
      if (e != null) {
        try {
          await TaskmaniaCalendar.deleteEvent(e.toInt());
        } catch (_) {}
      }
    }
    await _saveMap(repo, {});
    changes.value++;
  }

  /// Turns export off and removes every event Taskmania created on this phone.
  static Future<void> disableExport(Repository repo, AppSettings settings) async {
    await settings.setBool('calExport', false);
    await export(repo, settings);
  }

  static Future<List<DeviceCalendar>> calendars() async {
    if (!await hasPermission()) return const [];
    try {
      return await TaskmaniaCalendar.calendars();
    } catch (e) {
      debugPrint('calendars failed: $e');
      return const [];
    }
  }

  /// Events from the calendars chosen for display, minus the ones Taskmania exported itself
  /// (those are already shown as tasks). Never throws.
  static Future<List<CalendarEvent>> events(AppSettings settings, Repository repo, DateTime from, DateTime to) async {
    final ids = settings.calShowIds;
    if (!supported || ids.isEmpty || !await hasPermission()) return const [];
    try {
      final own = (await _loadMap(repo)).values.map((v) => ((v as Map)['e'] as num?)?.toInt()).toSet();
      final all = await TaskmaniaCalendar.instances(from, to, ids);
      return all.where((e) => !own.contains(e.eventId)).toList();
    } catch (e) {
      debugPrint('calendar instances failed: $e');
      return const [];
    }
  }

  static Future<void> open(CalendarEvent e) => TaskmaniaCalendar.openEvent(e);
}
