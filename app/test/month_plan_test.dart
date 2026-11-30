import 'package:flutter_test/flutter_test.dart';
import 'package:taskmania/domain/models.dart';
import 'package:taskmania/domain/month_plan.dart';

void main() {
  test('grid covers whole weeks around the month', () {
    // December 2026 starts on a Tuesday and ends on a Thursday.
    final (from, to) = MonthPlan.gridRange(DateTime(2026, 12), DateTime.monday);
    expect(from, DateTime(2026, 11, 30));
    expect(to, DateTime(2027, 1, 4));
    final (sFrom, sTo) = MonthPlan.gridRange(DateTime(2026, 12), DateTime.sunday);
    expect(sFrom, DateTime(2026, 11, 29));
    expect(sTo, DateTime(2027, 1, 3));
  });

  test('tasks land on their days; repeating tasks are projected', () {
    final from = DateTime(2026, 11, 30), to = DateTime(2027, 1, 4);
    final rent = TaskItem(title: 'rent', dueAt: DateTime(2026, 12, 1, 9), rrule: 'FREQ=WEEKLY');
    final trip = TaskItem(title: 'trip', startAt: DateTime(2026, 12, 20, 8));
    final done = TaskItem(title: 'done', status: TaskStatus.done, completedAt: DateTime(2026, 12, 3, 18));
    final skipped = TaskItem(title: 'skip', status: TaskStatus.wontDo, dueAt: DateTime(2026, 12, 4));
    final undated = TaskItem(title: 'someday');
    final plan = MonthPlan.build([rent, trip, done, skipped, undated], from, to);

    expect(plan[DateTime(2026, 12, 1)]!.single.projected, isFalse);
    final rentDays = plan.entries.where((e) => e.value.any((x) => x.task == rent)).map((e) => e.key.day).toList()
      ..sort();
    expect(rentDays, [1, 8, 15, 22, 29]);
    expect(plan[DateTime(2026, 12, 8)]!.single.projected, isTrue);
    expect(plan[DateTime(2026, 12, 20)]!.single.task, trip);
    expect(plan[DateTime(2026, 12, 3)]!.single.task, done);
    expect(plan[DateTime(2026, 12, 4)], isNull);
    expect(plan.values.expand((l) => l).any((e) => e.task == undated), isFalse);
  });
}
