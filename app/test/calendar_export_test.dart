import 'package:flutter_test/flutter_test.dart';
import 'package:taskmania/domain/calendar_export.dart';
import 'package:taskmania/domain/models.dart';

void main() {
  final now = DateTime(2026, 11, 30, 9);
  TaskItem task({DateTime? start, DateTime? due, bool allDay = false, int? effort}) => TaskItem(
        id: 't1',
        title: 'Write report',
        startAt: start,
        dueAt: due,
        isAllDay: allDay,
        effortMinutes: effort,
      );

  test('undated, done and deleted tasks have no event', () {
    expect(CalendarExport.specFor(task(), now: now), isNull);
    final done = task(due: now)..status = TaskStatus.done;
    expect(CalendarExport.specFor(done, now: now), isNull);
    final del = task(due: now)..deleted = true;
    expect(CalendarExport.specFor(del, now: now), isNull);
  });

  test('tasks far in the past or future are not mirrored', () {
    expect(CalendarExport.specFor(task(due: now.subtract(const Duration(days: 60))), now: now), isNull);
    expect(CalendarExport.specFor(task(due: now.add(const Duration(days: 500))), now: now), isNull);
  });

  test('start and due give the event span', () {
    final s = DateTime(2026, 12, 1, 10), d = DateTime(2026, 12, 1, 12);
    final e = CalendarExport.specFor(task(start: s, due: d), now: now)!;
    expect(e.start, s.millisecondsSinceEpoch);
    expect(e.end, d.millisecondsSinceEpoch);
    expect(e.allDay, isFalse);
  });

  test('deadline-only task blocks out its effort before the due time', () {
    final d = DateTime(2026, 12, 1, 17);
    final e = CalendarExport.specFor(task(due: d, effort: 90), now: now)!;
    expect(e.end, d.millisecondsSinceEpoch);
    expect(e.start, d.subtract(const Duration(minutes: 90)).millisecondsSinceEpoch);
    final e2 = CalendarExport.specFor(task(due: d), now: now)!;
    expect(e2.end - e2.start, const Duration(minutes: 30).inMilliseconds);
  });

  test('all-day tasks use UTC midnights covering the whole day', () {
    final e = CalendarExport.specFor(task(due: DateTime(2026, 12, 3), allDay: true), now: now)!;
    expect(e.allDay, isTrue);
    expect(e.start, DateTime.utc(2026, 12, 3).millisecondsSinceEpoch);
    expect(e.end, DateTime.utc(2026, 12, 4).millisecondsSinceEpoch);
  });

  test('hash changes when the task or target calendar changes', () {
    final t = task(due: DateTime(2026, 12, 1, 17));
    final h1 = CalendarExport.specFor(t, now: now)!.hash(5);
    expect(CalendarExport.specFor(t, now: now)!.hash(5), h1);
    expect(CalendarExport.specFor(t, now: now)!.hash(6), isNot(h1));
    t.title = 'Write the report';
    expect(CalendarExport.specFor(t, now: now)!.hash(5), isNot(h1));
  });

  group('edits made in a calendar app', () {
    int ms(DateTime d) => d.millisecondsSinceEpoch;

    test('the hash records what was written', () {
      final spec = CalendarExport.specFor(task(due: DateTime(2026, 12, 1, 17), effort: 60), now: now)!;
      final back = EventSpec.fromHash(spec.hash(7))!;
      expect([back.title, back.start, back.end, back.allDay], [spec.title, spec.start, spec.end, spec.allDay]);
      expect(back.differsFrom(spec.title, spec.start, spec.end, spec.allDay), isFalse);
      expect(EventSpec.fromHash('not a hash'), isNull);
    });

    test('moving a deadline event moves the due time; stretching it sets the effort', () {
      final t = task(due: DateTime(2026, 12, 1, 17), effort: 60);
      final w = CalendarExport.specFor(t, now: now)!;
      // moved one day later, same length
      expect(CalendarExport.applyEdit(t, w, w.title, ms(DateTime(2026, 12, 2, 16)), ms(DateTime(2026, 12, 2, 17)), false),
          isTrue);
      expect(t.dueAt, DateTime(2026, 12, 2, 17));
      expect(t.effortMinutes, 60);
      // stretched to 2 hours and renamed
      final w2 = CalendarExport.specFor(t, now: now)!;
      CalendarExport.applyEdit(t, w2, 'Report v2', ms(DateTime(2026, 12, 2, 15)), ms(DateTime(2026, 12, 2, 17)), false);
      expect(t.effortMinutes, 120);
      expect(t.title, 'Report v2');
    });

    test('a start–due range follows the event; all-day keeps the date', () {
      final r = task(start: DateTime(2026, 12, 1, 9), due: DateTime(2026, 12, 1, 11));
      final w = CalendarExport.specFor(r, now: now)!;
      CalendarExport.applyEdit(r, w, w.title, ms(DateTime(2026, 12, 3, 10)), ms(DateTime(2026, 12, 3, 12)), false);
      expect((r.startAt, r.dueAt), (DateTime(2026, 12, 3, 10), DateTime(2026, 12, 3, 12)));

      final a = task(due: DateTime(2026, 12, 3), allDay: true);
      final wa = CalendarExport.specFor(a, now: now)!;
      CalendarExport.applyEdit(
          a, wa, wa.title, DateTime.utc(2026, 12, 5).millisecondsSinceEpoch, DateTime.utc(2026, 12, 6).millisecondsSinceEpoch, true);
      expect(a.dueAt, DateTime(2026, 12, 5));
      expect(a.isAllDay, isTrue);
    });

    test('an unchanged event changes nothing', () {
      final t = task(due: DateTime(2026, 12, 1, 17));
      final w = CalendarExport.specFor(t, now: now)!;
      expect(CalendarExport.applyEdit(t, w, w.title, w.start, w.end, w.allDay), isFalse);
      expect(t.dueAt, DateTime(2026, 12, 1, 17));
    });
  });
}
