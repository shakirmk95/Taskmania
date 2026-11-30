import 'package:flutter/services.dart';

class DeviceCalendar {
  final int id;
  final String name;
  final String account;
  final String accountType;
  final int color;
  final bool writable;
  final bool visible;

  const DeviceCalendar(
      this.id, this.name, this.account, this.accountType, this.color, this.writable, this.visible);

  factory DeviceCalendar.fromMap(Map m) => DeviceCalendar(
        (m['id'] as num).toInt(),
        m['name'] as String? ?? '',
        m['account'] as String? ?? '',
        m['accountType'] as String? ?? '',
        (m['color'] as num?)?.toInt() ?? 0xFF4A90E2,
        m['writable'] == true,
        m['visible'] == true,
      );
}

class CalendarEvent {
  final int eventId;
  final int calendarId;
  final String title;
  final DateTime begin;
  final DateTime end;
  final bool allDay;
  final int color;
  final String? location;
  final String calendar;

  const CalendarEvent(this.eventId, this.calendarId, this.title, this.begin, this.end, this.allDay, this.color,
      this.location, this.calendar);

  factory CalendarEvent.fromMap(Map m) {
    final allDay = m['allDay'] == true;
    DateTime t(Object? v) {
      final u = DateTime.fromMillisecondsSinceEpoch((v as num).toInt(), isUtc: allDay);
      // All-day instances are UTC midnights; show them on the same calendar date locally.
      return allDay ? DateTime(u.year, u.month, u.day) : u;
    }

    return CalendarEvent(
      (m['eventId'] as num).toInt(),
      (m['calendarId'] as num).toInt(),
      m['title'] as String? ?? '(no title)',
      t(m['begin']),
      t(m['end']),
      allDay,
      (m['color'] as num?)?.toInt() ?? 0xFF4A90E2,
      m['location'] as String?,
      m['calendar'] as String? ?? '',
    );
  }
}

/// An event row as stored by the calendar provider.
class StoredEvent {
  final String title;
  final int start;
  final int end;
  final bool allDay;
  const StoredEvent(this.title, this.start, this.end, this.allDay);
}

/// Android CalendarContract bridge. Requires READ_CALENDAR/WRITE_CALENDAR to be granted.
class TaskmaniaCalendar {
  static const _ch = MethodChannel('taskmania/calendar');

  static Future<List<DeviceCalendar>> calendars() async {
    final r = await _ch.invokeListMethod<Map>('listCalendars') ?? const [];
    return r.map(DeviceCalendar.fromMap).toList();
  }

  static Future<int> ensureLocalCalendar({required String name, required String account, required int color}) async =>
      (await _ch.invokeMethod<num>('ensureLocalCalendar', {'name': name, 'account': account, 'color': color}))!
          .toInt();

  /// [start]/[end] are epoch ms; for all-day events they must be UTC midnights.
  static Future<int> upsertEvent({
    int? eventId,
    required int calendarId,
    required String title,
    String? description,
    required int start,
    required int end,
    bool allDay = false,
  }) async =>
      (await _ch.invokeMethod<num>('upsertEvent', {
        'eventId': eventId,
        'calendarId': calendarId,
        'title': title,
        'description': description,
        'start': start,
        'end': end,
        'allDay': allDay,
      }))!
          .toInt();

  static Future<bool> deleteEvent(int eventId) async =>
      await _ch.invokeMethod<bool>('deleteEvent', {'eventId': eventId}) ?? false;

  /// Current title and times of the given events, keyed by event id. Missing ids were deleted.
  /// Times are epoch ms as stored (UTC midnights for all-day events).
  static Future<Map<int, StoredEvent>> getEvents(List<int> eventIds) async {
    if (eventIds.isEmpty) return const {};
    final r = await _ch.invokeListMethod<Map>('getEvents', {'eventIds': eventIds}) ?? const [];
    return {
      for (final m in r)
        (m['eventId'] as num).toInt(): StoredEvent(
          (m['title'] as String?) ?? '',
          (m['start'] as num).toInt(),
          (m['end'] as num).toInt(),
          m['allDay'] == true,
        ),
    };
  }

  static Future<List<CalendarEvent>> instances(DateTime from, DateTime to, List<int> calendarIds) async {
    if (calendarIds.isEmpty) return const [];
    final r = await _ch.invokeListMethod<Map>('instances', {
          'from': from.millisecondsSinceEpoch,
          'to': to.millisecondsSinceEpoch,
          'calendarIds': calendarIds,
        }) ??
        const [];
    return r.map(CalendarEvent.fromMap).toList();
  }

  static Future<bool> openEvent(CalendarEvent e) async =>
      await _ch.invokeMethod<bool>('openEvent', {
        'eventId': e.eventId,
        'begin': e.begin.millisecondsSinceEpoch,
        'end': e.end.millisecondsSinceEpoch,
      }) ??
      false;
}
