import 'package:flutter_test/flutter_test.dart';
import 'package:taskmania/domain/models.dart';
import 'package:taskmania/domain/smart_parser.dart';

void main() {
  // Sunday 29 Nov 2026, 10:00
  final now = DateTime(2026, 11, 29, 10, 0);
  ParsedTask p(String s) => SmartParser.parse(s, now: now);

  test('tags, list, priority', () {
    final r = p('Buy milk #home #errand ~Shopping !high');
    expect(r.title, 'Buy milk');
    expect(r.tags, ['home', 'errand']);
    expect(r.listName, 'Shopping');
    expect(r.priority, 3);
    expect(r.dueAt, isNull);
  });

  test('priority shorthands and keywords', () {
    expect(p('a !!!').priority, 3);
    expect(p('a !!').priority, 2);
    expect(p('a !m').priority, 2);
    expect(p('a !').priority, 1);
    expect(p('fix prod outage asap').priority, 3);
    expect(p('fix prod outage asap').title, 'fix prod outage asap');
  });

  test('tomorrow at 5pm', () {
    final r = p('Call mom tomorrow at 5pm');
    expect(r.title, 'Call mom');
    expect(r.dueAt, DateTime(2026, 11, 30, 17, 0));
    expect(r.isAllDay, isFalse);
  });

  test('date only is all day', () {
    final r = p('Submit report on 12 Dec');
    expect(r.title, 'Submit report');
    expect(r.dueAt, DateTime(2026, 12, 12));
    expect(r.isAllDay, isTrue);
  });

  test('month first and year', () {
    expect(p('x Jan 5 2027').dueAt, DateTime(2027, 1, 5));
    expect(p('x on 2027-02-03').dueAt, DateTime(2027, 2, 3));
    expect(p('x by 25/12').dueAt, DateTime(2026, 12, 25));
  });

  test('past date without year rolls to next year', () {
    expect(p('x 3 Jan').dueAt, DateTime(2027, 1, 3));
  });

  test('weekday names', () {
    // now is Sunday 29th
    expect(p('Gym on Monday').dueAt, DateTime(2026, 11, 30));
    expect(p('Gym next fri').dueAt, DateTime(2026, 12, 4));
    expect(p('Review friday 10am').dueAt, DateTime(2026, 12, 4, 10));
    expect(p('Gym friday').title, 'Gym');
  });

  test('time only: today if future else tomorrow', () {
    expect(p('Standup 11:30').dueAt, DateTime(2026, 11, 29, 11, 30));
    expect(p('Standup 9am').dueAt, DateTime(2026, 11, 30, 9));
    expect(p('Dinner tonight').dueAt, DateTime(2026, 11, 29, 20));
    expect(p('call at 5').dueAt, DateTime(2026, 11, 29, 17));
  });

  test('time range sets start, due and effort', () {
    final r = p('Workshop tomorrow from 2pm to 4:30pm');
    expect(r.title, 'Workshop');
    expect(r.startAt, DateTime(2026, 11, 30, 14));
    expect(r.dueAt, DateTime(2026, 11, 30, 16, 30));
    expect(r.effortMinutes, 150);
  });

  test('numeric range without am/pm is not a time', () {
    final r = p('buy 2-3 apples');
    expect(r.title, 'buy 2-3 apples');
    expect(r.dueAt, isNull);
  });

  test('effort', () {
    expect(p('Write blog for 2h').effortMinutes, 120);
    expect(p('Write blog takes 1h 30m').effortMinutes, 90);
    expect(p('Write blog for 45 mins').effortMinutes, 45);
    expect(p('Write blog for 1.5 hours').title, 'Write blog');
  });

  test('relative in N', () {
    expect(p('Check oven in 30 minutes').dueAt, DateTime(2026, 11, 29, 10, 30));
    expect(p('Follow up in 3 days').dueAt, DateTime(2026, 12, 2));
    expect(p('Check oven in an hour').title, 'Check oven');
  });

  test('recurrence: monthly on 1st at 9am', () {
    final r = p('Pay rent every month on 1st 9am !high #bills ~Finance for 30m');
    expect(r.title, 'Pay rent');
    expect(r.rrule, 'FREQ=MONTHLY;BYMONTHDAY=1');
    expect(r.dueAt, DateTime(2026, 12, 1, 9));
    expect(r.priority, 3);
    expect(r.tags, ['bills']);
    expect(r.listName, 'Finance');
    expect(r.effortMinutes, 30);
  });

  test('recurrence: weekdays / specific days / daily', () {
    final a = p('Standup every weekday at 9:30am');
    expect(a.rrule, 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR');
    expect(a.dueAt, DateTime(2026, 11, 30, 9, 30));
    expect(a.title, 'Standup');

    final b = p('Gym every mon, wed and fri 7am');
    expect(b.rrule, 'FREQ=WEEKLY;BYDAY=MO,WE,FR');
    expect(b.dueAt, DateTime(2026, 11, 30, 7));
    expect(b.title, 'Gym');

    final c = p('Water plants daily');
    expect(c.rrule, 'FREQ=DAILY');
    expect(c.dueAt, DateTime(2026, 11, 29));
    expect(c.isAllDay, isTrue);

    expect(p('Backup every 2 weeks').rrule, 'FREQ=WEEKLY;INTERVAL=2');
    expect(p('Review every other day').rrule, 'FREQ=DAILY;INTERVAL=2');
  });

  test('reminder', () {
    final r = p('Flight tomorrow 6pm remind me 2h before');
    expect(r.title, 'Flight');
    expect(r.reminders.single.offsetMin, -120);
    expect(r.reminders.single.anchor, ReminderAnchor.due);
  });

  test('starts marker moves date to start', () {
    final r = p('Project X starts monday');
    expect(r.title, 'Project X');
    expect(r.startAt, DateTime(2026, 11, 30));
    expect(r.dueAt, isNull);
  });

  test('plain text untouched', () {
    final r = p('Read the book about monday mornings');
    expect(r.title.contains('Read the book'), isTrue);
  });

  test('category guesser', () {
    final lists = [
      TaskList(id: 'fin', name: 'Finance', keywords: ['rent', 'bill', 'tax']),
      TaskList(id: 'work', name: 'Work', keywords: ['meeting', 'client']),
    ];
    final g = CategoryGuesser();
    expect(g.guess('Pay electricity bill', lists), 'fin');
    expect(g.guess('Client meeting prep', lists), 'work');
    expect(g.guess('Walk the dog', lists), isNull);
    g.learn('Walk the dog', 'work');
    g.learn('Feed the dog', 'work');
    expect(g.guess('dog vet', lists), 'work');
  });
}
