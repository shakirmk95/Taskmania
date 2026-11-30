import 'models.dart';
import 'recurrence.dart';

/// One task shown on a calendar day.
class DayEntry {
  final TaskItem task;
  final DateTime when;

  /// A future occurrence of a repeating task (the task itself is dated earlier).
  final bool projected;
  const DayEntry(this.task, this.when, {this.projected = false});
}

/// Places tasks on the days of a date range for the month view.
class MonthPlan {
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Grid of whole weeks covering [month], starting on [firstWeekday] (DateTime.monday..sunday).
  static (DateTime from, DateTime to) gridRange(DateTime month, int firstWeekday) {
    final first = DateTime(month.year, month.month, 1);
    final back = (first.weekday - firstWeekday + 7) % 7;
    final from = DateTime(first.year, first.month, 1 - back);
    final last = DateTime(month.year, month.month + 1, 0);
    final fwd = (firstWeekday + 6 - last.weekday + 7) % 7;
    final to = DateTime(last.year, last.month, last.day + fwd + 1);
    return (from, to);
  }

  /// Entries per day (keys are local midnights) for days in [from, to).
  /// Open tasks sit on their due date (or start date), done tasks on their due date or the day
  /// they were completed, and repeating tasks also show their next occurrences.
  static Map<DateTime, List<DayEntry>> build(Iterable<TaskItem> tasks, DateTime from, DateTime to) {
    final out = <DateTime, List<DayEntry>>{};
    void put(TaskItem t, DateTime when, {bool projected = false}) {
      if (when.isBefore(from) || !when.isBefore(to)) return;
      out.putIfAbsent(_day(when), () => []).add(DayEntry(t, when, projected: projected));
    }

    for (final t in tasks) {
      if (t.deleted || t.status == TaskStatus.wontDo) continue;
      final date = t.dueAt ?? t.startAt ?? (t.isDone ? t.completedAt : null);
      if (date == null) continue;
      put(t, date);
      final rec = t.isOpen ? Recurrence.tryParse(t.rrule) : null;
      if (rec == null) continue;
      var occ = date;
      for (var i = 0; i < 400; i++) {
        occ = rec.next(occ, date);
        if (!occ.isBefore(to)) break;
        put(t, occ, projected: true);
      }
    }
    for (final list in out.values) {
      list.sort((a, b) {
        if (a.task.isOpen != b.task.isOpen) return a.task.isOpen ? -1 : 1;
        if (a.task.isAllDay != b.task.isAllDay) return a.task.isAllDay ? -1 : 1;
        final c = a.when.compareTo(b.when);
        return c != 0 ? c : b.task.priority.compareTo(a.task.priority);
      });
    }
    return out;
  }
}
