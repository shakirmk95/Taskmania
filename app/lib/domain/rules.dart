import 'models.dart';
import 'recurrence.dart';

/// User-tunable thresholds (persisted in Settings).
class RuleSettings {
  int startLeadMin;
  int dueLeadMin;
  int urgentWithinHours;
  int importantMinPriority;

  /// Warn when available time < remaining effort * this factor.
  double riskFactor;

  RuleSettings({
    this.startLeadMin = 10,
    this.dueLeadMin = 60,
    this.urgentWithinHours = 48,
    this.importantMinPriority = 2,
    this.riskFactor = 1.2,
  });
}

enum Risk { none, atRisk, cannotFinish, overdue }

class DeadlineRules {
  /// Risk of missing the deadline given remaining effort.
  static Risk risk(TaskItem t, {DateTime? now, double factor = 1.2}) {
    final n = now ?? DateTime.now();
    final due = t.dueAt;
    if (!t.isOpen || due == null) return Risk.none;
    final end = t.isAllDay ? DateTime(due.year, due.month, due.day, 23, 59) : due;
    if (end.isBefore(n)) return Risk.overdue;
    final remaining = t.remainingEffortMinutes;
    if (remaining == null || remaining == 0) return Risk.none;
    final available = end.difference(n).inMinutes;
    if (available < remaining) return Risk.cannotFinish;
    if (available < remaining * factor) return Risk.atRisk;
    return Risk.none;
  }

  /// The moment from which the task becomes "at risk" (for scheduling a warning).
  static DateTime? riskWarningAt(TaskItem t, {double factor = 1.2}) {
    final due = t.dueAt;
    final remaining = t.remainingEffortMinutes;
    if (!t.isOpen || due == null || remaining == null || remaining == 0) return null;
    final end = t.isAllDay ? DateTime(due.year, due.month, due.day, 23, 59) : due;
    return end.subtract(Duration(minutes: (remaining * factor).ceil()));
  }

  /// Eisenhower quadrant 1..4: 1 urgent+important, 2 important, 3 urgent, 4 neither.
  static int quadrant(TaskItem t, RuleSettings s, {DateTime? now}) {
    final o = t.quadrantOverride;
    if (o != null && o >= 1 && o <= 4) return o;
    final n = now ?? DateTime.now();
    final important = t.priority >= s.importantMinPriority;
    final due = t.dueAt;
    final urgent = due != null && due.isBefore(n.add(Duration(hours: s.urgentWithinHours)));
    if (important && urgent) return 1;
    if (important) return 2;
    if (urgent) return 3;
    return 4;
  }

  /// Completing a repeating task: returns the completed snapshot (to keep in history) and mutates
  /// [t] in place to its next occurrence. Returns null if [t] does not repeat.
  static TaskItem? advanceRecurring(TaskItem t, {DateTime? now}) {
    final rec = Recurrence.tryParse(t.rrule);
    if (rec == null) return null;
    final n = now ?? DateTime.now();
    final due = t.dueAt ?? t.startAt ?? n;
    final anchor = t.repeatFrom == 'completion'
        ? DateTime(n.year, n.month, n.day, due.hour, due.minute)
        : due;
    var next = rec.next(anchor, anchor);
    final todayStart = DateTime(n.year, n.month, n.day);
    var guard = 0;
    while (next.isBefore(todayStart) && guard++ < 1000) {
      next = rec.next(next, anchor);
    }
    final done = t.copy();
    final snapshot = TaskItem.fromJson({...done.toJson(), 'id': newId(), 'rrule': null})
      ..status = TaskStatus.done
      ..completedAt = n;

    final shift = next.difference(due);
    if (t.dueAt != null) t.dueAt = next;
    if (t.startAt != null) t.startAt = t.startAt!.add(shift);
    if (t.dueAt == null && t.startAt == null) t.dueAt = next;
    t.consumedMinutes = 0;
    t.timerStartedAt = null;
    t.descriptionMd = t.descriptionMd.replaceAll(RegExp(r'- \[[xX]\]'), '- [ ]');
    for (final s in t.subtasks) {
      s.done = false;
    }
    return snapshot;
  }
}
