import 'package:intl/intl.dart';

import 'models.dart';

/// The task lists shown by home-screen widgets / desktop sticky notes.
/// Mirrors android/.../widgets/WidgetTasks.kt so both platforms show the same thing.
class WidgetLists {
  static DateTime _sod(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime? sortTime(TaskItem t) => t.dueAt ?? t.startAt;

  static bool isOverdue(TaskItem t, DateTime now) {
    final d = t.dueAt;
    if (d == null) return false;
    return t.isAllDay ? d.isBefore(_sod(now)) : d.isBefore(now);
  }

  static Iterable<TaskItem> _dated(Iterable<TaskItem> all, DateTime now) {
    final horizon = _sod(now).add(const Duration(days: 31));
    return all.where((t) => t.isOpen && !t.deleted && sortTime(t) != null && sortTime(t)!.isBefore(horizon));
  }

  /// Due today or overdue, or starting today.
  static List<TaskItem> today(Iterable<TaskItem> all, DateTime now) {
    final sod = _sod(now), eod = sod.add(const Duration(days: 1));
    final out = _dated(all, now).where((t) {
      final d = t.dueAt, s = t.startAt;
      return (d != null && d.isBefore(eod)) || (s != null && !s.isBefore(sod) && s.isBefore(eod));
    }).toList();
    int b(bool x) => x ? 0 : 1;
    out.sort((x, y) {
      var c = b(isOverdue(x, now)).compareTo(b(isOverdue(y, now)));
      if (c != 0) return c;
      c = b(x.isAllDay).compareTo(b(y.isAllDay));
      if (c != 0) return c;
      c = sortTime(x)!.compareTo(sortTime(y)!);
      return c != 0 ? c : y.priority.compareTo(x.priority);
    });
    return out;
  }

  /// Every dated open task in the next month (and overdue), by time.
  static List<TaskItem> agenda(Iterable<TaskItem> all, DateTime now) {
    final out = _dated(all, now).toList()
      ..sort((x, y) {
        final c = sortTime(x)!.compareTo(sortTime(y)!);
        return c != 0 ? c : y.priority.compareTo(x.priority);
      });
    return out;
  }

  static String _time(DateTime d) => DateFormat.jm().format(d);

  static String dayLabel(DateTime d, DateTime now) {
    // calendar-day difference, immune to DST days of 23/25 hours
    final diff = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    if (diff == -1) return 'Yesterday';
    if (diff >= 2 && diff <= 6) return DateFormat('EEEE').format(d);
    return DateFormat('EEE, d MMM').format(d);
  }

  static String todayLine(TaskItem t, DateTime now) {
    final d = t.dueAt, s = t.startAt;
    final String line;
    if (isOverdue(t, now)) {
      line = 'Overdue · ${dayLabel(d!, now)}${t.isAllDay ? '' : ' ${_time(d)}'}';
    } else if (d != null && t.isAllDay) {
      line = 'All day';
    } else if (d != null && s != null) {
      line = '${_time(s)} – ${_time(d)}';
    } else if (d != null) {
      line = _time(d);
    } else {
      line = 'Starts ${_time(s!)}';
    }
    return t.rrule != null ? '$line  ↻' : line;
  }

  static String agendaLine(TaskItem t, DateTime now) {
    final ms = sortTime(t)!;
    final prefix = isOverdue(t, now) ? 'Overdue · ' : '';
    final start = t.dueAt == null ? 'Starts ' : '';
    final time = t.isAllDay ? '' : ' · ${_time(ms)}';
    return '$prefix$start${dayLabel(ms, now)}$time${t.rrule != null ? '  ↻' : ''}';
  }
}
