import 'package:flutter_test/flutter_test.dart';
import 'package:taskmania/domain/models.dart';
import 'package:taskmania/domain/recurrence.dart';
import 'package:taskmania/domain/rules.dart';

void main() {
  group('Recurrence', () {
    test('parse/serialize roundtrip', () {
      const s = 'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE';
      expect(Recurrence.tryParse(s).toString(), s);
      expect(Recurrence.tryParse('garbage'), isNull);
    });

    test('daily', () {
      const r = Recurrence(Freq.daily);
      final a = DateTime(2026, 11, 29, 9);
      expect(r.next(a, a), DateTime(2026, 11, 30, 9));
      const r3 = Recurrence(Freq.daily, interval: 3);
      expect(r3.next(DateTime(2026, 12, 5, 12), a), DateTime(2026, 12, 8, 9));
    });

    test('weekly by days', () {
      const r = Recurrence(Freq.weekly, byDay: [1, 3, 5]); // Mon Wed Fri
      final mon = DateTime(2026, 11, 30, 7);
      expect(r.next(mon, mon), DateTime(2026, 12, 2, 7));
      final fri = DateTime(2026, 12, 4, 7);
      expect(r.next(fri, fri), DateTime(2026, 12, 7, 7));
    });

    test('bi-weekly', () {
      const r = Recurrence(Freq.weekly, interval: 2);
      final mon = DateTime(2026, 11, 30, 7);
      expect(r.next(mon, mon), DateTime(2026, 12, 14, 7));
    });

    test('monthly clamps to month length', () {
      const r = Recurrence(Freq.monthly, byMonthDay: 31);
      final jan = DateTime(2027, 1, 31, 8);
      expect(r.next(jan, jan), DateTime(2027, 2, 28, 8));
    });

    test('yearly', () {
      const r = Recurrence(Freq.yearly);
      final d = DateTime(2026, 2, 14);
      expect(r.next(d, d), DateTime(2027, 2, 14));
    });

    test('describe', () {
      expect(const Recurrence(Freq.weekly, byDay: [1, 2, 3, 4, 5]).describe(), 'Every weekday');
      expect(const Recurrence(Freq.monthly, byMonthDay: 1).describe(), 'Monthly on day 1');
    });
  });

  group('Deadline rules', () {
    final now = DateTime(2026, 11, 29, 10);

    test('risk levels', () {
      final t = TaskItem(title: 't', dueAt: DateTime(2026, 11, 29, 12), effortMinutes: 110);
      expect(DeadlineRules.risk(t, now: now), Risk.atRisk); // 120 available < 110 * 1.2
      t.effortMinutes = 150;
      expect(DeadlineRules.risk(t, now: now), Risk.cannotFinish);
      t.effortMinutes = 60;
      expect(DeadlineRules.risk(t, now: now), Risk.none);
      t.consumedMinutes = 60;
      expect(DeadlineRules.risk(t, now: now), Risk.none);
      t.dueAt = DateTime(2026, 11, 29, 9);
      expect(DeadlineRules.risk(t, now: now), Risk.overdue);
    });

    test('risk warning time', () {
      final t = TaskItem(title: 't', dueAt: DateTime(2026, 11, 29, 18), effortMinutes: 100);
      expect(DeadlineRules.riskWarningAt(t), DateTime(2026, 11, 29, 16));
    });

    test('eisenhower quadrants', () {
      final s = RuleSettings();
      TaskItem t(int p, DateTime? due) => TaskItem(title: 'x', priority: p, dueAt: due);
      final soon = now.add(const Duration(hours: 5));
      final later = now.add(const Duration(days: 10));
      expect(DeadlineRules.quadrant(t(3, soon), s, now: now), 1);
      expect(DeadlineRules.quadrant(t(3, later), s, now: now), 2);
      expect(DeadlineRules.quadrant(t(0, soon), s, now: now), 3);
      expect(DeadlineRules.quadrant(t(1, null), s, now: now), 4);
      expect(DeadlineRules.quadrant(t(1, null)..quadrantOverride = 2, s, now: now), 2);
    });

    test('advance recurring from due', () {
      final t = TaskItem(
        title: 'rent',
        dueAt: DateTime(2026, 11, 1, 9),
        rrule: 'FREQ=MONTHLY;BYMONTHDAY=1',
        consumedMinutes: 10,
        descriptionMd: '- [x] a\n- [ ] b',
      );
      final snap = DeadlineRules.advanceRecurring(t, now: now)!;
      expect(snap.isDone, isTrue);
      expect(snap.id, isNot(t.id));
      expect(t.dueAt, DateTime(2026, 12, 1, 9));
      expect(t.consumedMinutes, 0);
      expect(t.descriptionMd, '- [ ] a\n- [ ] b');
    });

    test('advance recurring from completion', () {
      final t = TaskItem(
        title: 'water',
        dueAt: DateTime(2026, 11, 20, 8),
        rrule: 'FREQ=DAILY;INTERVAL=3',
        repeatFrom: 'completion',
      );
      DeadlineRules.advanceRecurring(t, now: now);
      expect(t.dueAt, DateTime(2026, 12, 2, 8));
    });

    test('recurring task: snapshot keeps ticked subtasks, next occurrence is reset', () {
      final t = TaskItem(
        title: 'weekly review',
        dueAt: DateTime(2026, 11, 29, 17),
        rrule: 'FREQ=WEEKLY',
        subtasks: [Subtask(title: 'inbox zero', done: true), Subtask(title: 'plan week')],
      );
      final snap = DeadlineRules.advanceRecurring(t, now: now)!;
      expect(snap.subtasks.map((s) => s.done), [true, false]);
      expect(t.subtasks.map((s) => s.done), [false, false]);
      expect(t.subtasksDone, 0);
    });
  });

  test('subtasks round-trip through JSON and old documents without them load', () {
    final t = TaskItem(title: 'trip', subtasks: [Subtask(title: 'tickets', done: true), Subtask(title: 'hotel')]);
    final back = TaskItem.fromJson(t.toJson());
    expect(back.subtasks.map((s) => (s.id, s.title, s.done)), t.subtasks.map((s) => (s.id, s.title, s.done)));
    expect(back.subtasksDone, 1);
    final old = t.toJson()..remove('subtasks');
    expect(TaskItem.fromJson(old).subtasks, isEmpty);
  });
}
