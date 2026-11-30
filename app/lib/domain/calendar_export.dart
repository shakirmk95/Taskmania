import 'dart:convert';

import 'models.dart';

/// What a task looks like as a calendar event.
class EventSpec {
  final String title;
  final String description;
  final int start; // epoch ms (UTC midnight for all-day)
  final int end;
  final bool allDay;
  const EventSpec(this.title, this.description, this.start, this.end, this.allDay);

  /// Stable fingerprint so unchanged tasks are not rewritten on every pass.
  String hash(int calendarId) => base64Url.encode(utf8.encode(jsonEncode([calendarId, title, description, start, end, allDay])));
}

class CalendarExport {
  /// Only tasks inside this window are mirrored, so the phone calendar is not flooded with history.
  static const pastDays = 30;
  static const futureDays = 400;

  static int _utcMidnight(DateTime local) => DateTime.utc(local.year, local.month, local.day).millisecondsSinceEpoch;

  /// The event for [t], or null when it should not be in the calendar
  /// (done, deleted, no date, or outside the mirrored window).
  static EventSpec? specFor(TaskItem t, {DateTime? now}) {
    if (t.deleted || !t.isOpen) return null;
    final s = t.startAt, d = t.dueAt;
    if (s == null && d == null) return null;
    final n = now ?? DateTime.now();
    final anchor = d ?? s!;
    if (anchor.isBefore(n.subtract(const Duration(days: pastDays))) ||
        anchor.isAfter(n.add(const Duration(days: futureDays)))) {
      return null;
    }

    final desc = StringBuffer();
    if (t.descriptionMd.trim().isNotEmpty) {
      desc
        ..writeln(t.descriptionMd.trim())
        ..writeln();
    }
    if (t.effortMinutes != null && t.effortMinutes! > 0) desc.writeln('Effort: ${t.effortMinutes} min');
    if (t.tags.isNotEmpty) desc.writeln(t.tags.map((x) => '#$x').join(' '));
    desc.write('Added by Taskmania');

    if (t.isAllDay) {
      final a = s ?? d!;
      final b = d ?? s!;
      final start = _utcMidnight(a);
      var end = _utcMidnight(b) + const Duration(days: 1).inMilliseconds;
      if (end <= start) end = start + const Duration(days: 1).inMilliseconds;
      return EventSpec(t.title, desc.toString(), start, end, true);
    }

    final effort = Duration(minutes: t.effortMinutes ?? 0);
    DateTime a, b;
    if (s != null && d != null && d.isAfter(s)) {
      a = s;
      b = d;
    } else if (d != null) {
      // A deadline: block out the effort before it, or a short 30 min marker.
      a = d.subtract(effort > Duration.zero ? effort : const Duration(minutes: 30));
      b = d;
    } else {
      a = s!;
      b = s.add(effort > Duration.zero ? effort : const Duration(minutes: 30));
    }
    return EventSpec(t.title, desc.toString(), a.millisecondsSinceEpoch, b.millisecondsSinceEpoch, false);
  }
}
