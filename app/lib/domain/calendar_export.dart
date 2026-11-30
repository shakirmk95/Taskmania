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

  /// Stable fingerprint so unchanged tasks are not rewritten on every pass. It also records what
  /// was written, so edits made in a calendar app can be detected ([fromHash]).
  String hash(int calendarId) => base64Url.encode(utf8.encode(jsonEncode([calendarId, title, description, start, end, allDay])));

  /// The spec that produced [hash], or null if it cannot be read.
  static EventSpec? fromHash(String? hash) {
    if (hash == null) return null;
    try {
      final l = jsonDecode(utf8.decode(base64Url.decode(hash))) as List;
      return EventSpec(l[1] as String, l[2] as String, (l[3] as num).toInt(), (l[4] as num).toInt(), l[5] == true);
    } catch (_) {
      return null;
    }
  }

  /// True when the stored event no longer matches what Taskmania wrote (the description is ignored:
  /// it only carries Taskmania's own notes).
  bool differsFrom(String title, int start, int end, bool allDay) =>
      title != this.title || start != this.start || end != this.end || allDay != this.allDay;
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

  static DateTime _localDayOfUtc(int ms) {
    final u = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    return DateTime(u.year, u.month, u.day);
  }

  /// Applies an edit made to the task's event in a calendar app ([written] is what Taskmania
  /// last wrote). Title and times are taken over, mapped back the way [specFor] maps them out:
  /// a start–due range stays a range, a deadline keeps the event's end as its due time, and a
  /// changed length becomes the effort. Returns true if the task changed.
  static bool applyEdit(TaskItem t, EventSpec written, String title, int start, int end, bool allDay) {
    var changed = false;
    final newTitle = title.trim();
    if (newTitle.isNotEmpty && newTitle != written.title && newTitle != t.title) {
      t.title = newTitle;
      changed = true;
    }
    if (start == written.start && end == written.end && allDay == written.allDay) return changed;

    final hasStart = t.startAt != null, hasDue = t.dueAt != null;
    if (allDay) {
      final first = _localDayOfUtc(start);
      var last = _localDayOfUtc(end - const Duration(days: 1).inMilliseconds);
      if (last.isBefore(first)) last = first;
      t.isAllDay = true;
      if (hasStart && hasDue) {
        t.startAt = first;
        t.dueAt = last;
      } else if (hasDue) {
        t.dueAt = last;
      } else {
        t.startAt = first;
      }
    } else {
      final s = DateTime.fromMillisecondsSinceEpoch(start);
      final e = DateTime.fromMillisecondsSinceEpoch(end);
      final minutes = e.difference(s).inMinutes;
      final lengthChanged = written.allDay || (end - start) != (written.end - written.start);
      t.isAllDay = false;
      if (hasStart && hasDue) {
        t.startAt = s;
        t.dueAt = e;
      } else if (hasDue) {
        t.dueAt = e;
        if (lengthChanged && !written.allDay && minutes > 0) t.effortMinutes = minutes;
      } else {
        t.startAt = s;
        if (lengthChanged && !written.allDay && minutes > 0) t.effortMinutes = minutes;
      }
    }
    return true;
  }
}
