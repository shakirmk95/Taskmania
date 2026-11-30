import 'package:flutter_test/flutter_test.dart';
import 'package:taskmania/backend/firestore_codec.dart';
import 'package:taskmania/domain/models.dart';
import 'package:taskmania/domain/widget_lists.dart';

void main() {
  group('Firestore REST codec', () {
    test('round-trips task-like JSON', () {
      final json = <String, dynamic>{
        'id': 'a',
        'title': 'Pay rent',
        'priority': 3,
        'ratio': 0.5,
        'done': false,
        'dueAt': 1796001960000,
        'tags': ['bills', 'home'],
        'reminders': [
          {'anchor': 'due', 'offsetMin': -60},
        ],
        'rrule': null,
      };
      final enc = FirestoreCodec.encodeFields(json);
      expect(enc['priority'], {'integerValue': '3'});
      expect(enc['rrule'], {'nullValue': null});
      expect(FirestoreCodec.decodeFields(enc), json);
    });

    test('timestamps keep microseconds and accept nanoseconds', () {
      expect(FirestoreCodec.timestampToUs('2026-11-30T01:02:03.123456789Z'),
          DateTime.utc(2026, 11, 30, 1, 2, 3, 123, 456).microsecondsSinceEpoch);
      expect(FirestoreCodec.timestampToUs('2026-11-30T01:02:03Z'),
          DateTime.utc(2026, 11, 30, 1, 2, 3).microsecondsSinceEpoch);
      final us = DateTime.utc(2026, 1, 2, 3, 4, 5, 6, 7).microsecondsSinceEpoch;
      expect(FirestoreCodec.timestampToUs(FirestoreCodec.usToTimestamp(us)), us);
    });

    test('decoded syncedAt is an int in microseconds', () {
      final d = FirestoreCodec.decodeFields({
        'syncedAt': {'timestampValue': '2026-11-30T00:00:00.000001Z'},
      });
      expect(d['syncedAt'], DateTime.utc(2026, 11, 30).microsecondsSinceEpoch + 1);
    });
  });

  group('Sticky note / widget lists', () {
    final now = DateTime(2026, 11, 30, 9);
    TaskItem t(String id, {DateTime? due, DateTime? start, bool allDay = false, int p = 0}) =>
        TaskItem(id: id, title: id, dueAt: due, startAt: start, isAllDay: allDay, priority: p);

    test('today: overdue first, then all-day, then by time', () {
      final all = [
        t('later', due: DateTime(2026, 11, 30, 17)),
        t('allday', due: DateTime(2026, 11, 30), allDay: true),
        t('overdue', due: DateTime(2026, 11, 29, 10)),
        t('tomorrow', due: DateTime(2026, 12, 1, 10)),
        t('starts', start: DateTime(2026, 11, 30, 11)),
        t('nodate'),
      ];
      expect(WidgetLists.today(all, now).map((e) => e.id), ['overdue', 'allday', 'starts', 'later']);
    });

    test('agenda covers the next month by time and skips done tasks', () {
      final done = t('done', due: DateTime(2026, 11, 30, 10))..status = TaskStatus.done;
      final all = [
        t('far', due: DateTime(2027, 3, 1)),
        t('b', due: DateTime(2026, 12, 2, 9)),
        t('a', due: DateTime(2026, 12, 1, 9)),
        done,
      ];
      expect(WidgetLists.agenda(all, now).map((e) => e.id), ['a', 'b']);
    });

    test('lines show overdue and day labels', () {
      expect(WidgetLists.todayLine(t('x', due: DateTime(2026, 11, 30), allDay: true), now), 'All day');
      expect(WidgetLists.agendaLine(t('x', due: DateTime(2026, 12, 1), allDay: true), now), 'Tomorrow');
      expect(WidgetLists.todayLine(t('x', due: DateTime(2026, 11, 29, 10)), now), startsWith('Overdue · Yesterday'));
    });
  });
}
