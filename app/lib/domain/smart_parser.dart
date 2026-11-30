import 'models.dart';
import 'recurrence.dart';

/// Result of parsing a quick-add line such as
/// `Pay rent every month on 1st 9am !high #bills ~Finance for 30m`.
class ParsedTask {
  String title = '';
  int? priority;
  final List<String> tags = [];
  String? listName;
  DateTime? startAt;
  DateTime? dueAt;
  bool isAllDay = false;
  int? effortMinutes;
  String? rrule;
  final List<Reminder> reminders = [];

  /// Human readable fragments recognised, for the live preview chips.
  final List<String> recognised = [];

  @override
  String toString() =>
      'ParsedTask(title: $title, pri: $priority, tags: $tags, list: $listName, start: $startAt, '
      'due: $dueAt, allDay: $isAllDay, effort: $effortMinutes, rrule: $rrule, reminders: ${reminders.length})';
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};
const _wd = {'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6, 'sun': 7};

const _monthRe =
    r'(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';
const _dayRe =
    r'(mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)';
const _fullDayRe = r'(monday|tuesday|wednesday|thursday|friday|saturday|sunday)';

class SmartParser {
  /// [now] is injectable for tests.
  static ParsedTask parse(String input, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final r = ParsedTask();
    var text = ' ${input.trim()} ';

    // Utility: run regex, call handler on first match, blank out the match.
    // A handler can set [skip] to reject the match (text is left untouched).
    var skip = false;
    bool take(String pattern, void Function(RegExpMatch m) handler, {bool all = false}) {
      final re = RegExp(pattern, caseSensitive: false, unicode: true);
      var found = false;
      while (true) {
        final m = re.firstMatch(text);
        if (m == null) break;
        skip = false;
        handler(m);
        if (skip) break;
        text = '${text.substring(0, m.start)} ${text.substring(m.end)}';
        found = true;
        if (!all) break;
      }
      return found;
    }

    // ---- tags & list -----------------------------------------------------
    take(r'(?<=\s)#([\p{L}\p{N}_\-/]+)', (m) {
      final t = m.group(1)!;
      if (!r.tags.contains(t)) r.tags.add(t);
    }, all: true);
    if (r.tags.isNotEmpty) r.recognised.add(r.tags.map((t) => '#$t').join(' '));

    take(r'(?<=\s)[~^]([\p{L}\p{N}_\-]+)', (m) => r.listName = m.group(1));
    if (r.listName != null) r.recognised.add('List: ${r.listName}');

    // ---- priority ----------------------------------------------------------
    take(r'(?<=\s)!(high|hi|h|3|!!|medium|med|m|2|!|low|lo|l|1|0|none)?(?=\s)', (m) {
      final g = (m.group(1) ?? '').toLowerCase();
      r.priority = switch (g) {
        'high' || 'hi' || 'h' || '3' || '!!' => 3,
        'medium' || 'med' || 'm' || '2' || '!' => 2,
        '0' || 'none' => 0,
        _ => 1,
      };
    });
    if (r.priority == null &&
        RegExp(r'\b(urgent|asap|critical|important|immediately)\b', caseSensitive: false)
            .hasMatch(text)) {
      r.priority = 3;
    }
    if (r.priority != null && r.priority! > 0) {
      r.recognised.add('Priority: ${const ['', 'Low', 'Medium', 'High'][r.priority!]}');
    }

    // ---- reminder ------------------------------------------------------------
    take(r'\bremind(?:\s+me)?\s+(\d+)\s*(m|mins?|minutes?|h|hrs?|hours?|d|days?)\s+(?:before|early|earlier)\b',
        (m) {
      final v = int.parse(m.group(1)!);
      final mins = _unitToMinutes(v.toDouble(), m.group(2)!);
      r.reminders.add(Reminder(ReminderAnchor.due, -mins));
      r.recognised.add('Remind ${r.reminders.last.describe()}');
    });

    // ---- effort ----------------------------------------------------------------
    take(
        r'\b(?:for|takes?|effort|est(?:imate)?|needs?)\s+(\d+(?:\.\d+)?)\s*(h|hrs?|hours?|m|mins?|minutes?)(?:\s*(\d+)\s*(?:m|mins?|minutes?))?\b',
        (m) {
      var mins = _unitToMinutes(double.parse(m.group(1)!), m.group(2)!);
      if (m.group(3) != null) mins += int.parse(m.group(3)!);
      r.effortMinutes = mins;
      r.recognised.add('Effort: ${formatMinutes(mins)}');
    });

    // ---- recurrence --------------------------------------------------------------
    Recurrence? rec;
    take(
        r'\bevery\s+(other\s+)?(?:(\d+)\s+)?(day|days|weekday|weekdays|weekend|weekends|week|weeks|month|months|year|years)\b(?:\s+on\s+(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?\b)?',
        (m) {
      final interval = m.group(1) != null ? 2 : int.tryParse(m.group(2) ?? '') ?? 1;
      final unit = m.group(3)!.toLowerCase();
      final dom = int.tryParse(m.group(4) ?? '');
      if (unit.startsWith('weekday')) {
        rec = const Recurrence(Freq.weekly, byDay: [1, 2, 3, 4, 5]);
      } else if (unit.startsWith('weekend')) {
        rec = const Recurrence(Freq.weekly, byDay: [6, 7]);
      } else if (unit.startsWith('day')) {
        rec = Recurrence(Freq.daily, interval: interval);
      } else if (unit.startsWith('week')) {
        rec = Recurrence(Freq.weekly, interval: interval);
      } else if (unit.startsWith('month')) {
        rec = Recurrence(Freq.monthly, interval: interval, byMonthDay: dom);
      } else {
        rec = Recurrence(Freq.yearly, interval: interval);
      }
    });
    if (rec == null) {
      take('\\bevery\\s+(other\\s+)?($_dayRe(?:\\s*(?:,|and|&)\\s*$_dayRe)*)\\b', (m) {
        final days = RegExp(_dayRe, caseSensitive: false)
            .allMatches(m.group(2)!)
            .map((d) => _wd[d.group(0)!.substring(0, 3).toLowerCase()]!)
            .toSet()
            .toList()
          ..sort();
        rec = Recurrence(Freq.weekly, interval: m.group(1) != null ? 2 : 1, byDay: days);
      });
    }
    if (rec == null) {
      take(r'\b(daily|weekly|monthly|yearly|annually)\b', (m) {
        rec = Recurrence(switch (m.group(1)!.toLowerCase()) {
          'daily' => Freq.daily,
          'weekly' => Freq.weekly,
          'monthly' => Freq.monthly,
          _ => Freq.yearly,
        });
      });
    }
    if (rec != null) {
      r.rrule = rec.toString();
      r.recognised.add(rec!.describe());
    }

    // ---- times ---------------------------------------------------------------
    (int, int)? time;
    (int, int)? endTime;
    DateTime? absolute; // "in 2 hours"
    DateTime? date;
    var isStart = false;

    take(
        r'\b(?:(from)\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:-|–|to|till|until)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b(?=\s)',
        (m) {
      final hasFrom = m.group(1) != null;
      final strong = m.group(4) != null || m.group(7) != null || m.group(3) != null || m.group(6) != null;
      if (!hasFrom && !strong) {
        skip = true; // "2-3 apples": not a time
        return;
      }
      final ap2 = m.group(7);
      final ap1 = m.group(4) ?? ap2;
      time = _hm(int.parse(m.group(2)!), int.tryParse(m.group(3) ?? '') ?? 0, ap1);
      endTime = _hm(int.parse(m.group(5)!), int.tryParse(m.group(6) ?? '') ?? 0, ap2 ?? ap1);
      if (endTime != null && time != null && _toMin(endTime!) <= _toMin(time!) && ap2 == null) {
        endTime = (endTime!.$1 + 12, endTime!.$2); // "from 11 to 1" => 11:00-13:00
      }
    });

    if (time == null) {
      take(r'(?:\bat\s+|@\s*)?\b(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)(?=\s)', (m) {
        time = _hm(int.parse(m.group(1)!), int.tryParse(m.group(2) ?? '') ?? 0,
            m.group(3)!.replaceAll('.', ''));
      });
    }
    if (time == null) {
      take(r'(?:\bat\s+|@\s*)\b(\d{1,2})(?::(\d{2}))?\b(?=\s)', (m) {
        var h = int.parse(m.group(1)!);
        if (h >= 1 && h <= 7) h += 12; // "at 5" => 17:00
        time = _hm(h, int.tryParse(m.group(2) ?? '') ?? 0, null);
      });
    }
    if (time == null) {
      take(r'\b([01]?\d|2[0-3]):([0-5]\d)\b', (m) {
        time = (int.parse(m.group(1)!), int.parse(m.group(2)!));
      });
    }
    if (time == null) {
      take(r'\b(?:at\s+)?(noon|midday|midnight)\b', (m) {
        time = m.group(1)!.toLowerCase() == 'midnight' ? (23, 59) : (12, 0);
      });
    }
    if (time == null) {
      take(r'\b(?:in\s+the\s+|this\s+)?(morning|afternoon|evening|tonight)\b', (m) {
        final w = m.group(1)!.toLowerCase();
        time = switch (w) {
          'morning' => (9, 0),
          'afternoon' => (14, 0),
          'evening' => (18, 0),
          _ => (20, 0),
        };
        if (w == 'tonight') date = today;
      });
    }

    // ---- relative "in N ..." ---------------------------------------------------------
    take(r'\bin\s+(\d+|an?|half\s+an?)\s*(minutes?|mins?|hours?|hrs?|h|days?|weeks?|months?)\b',
        (m) {
      final q = m.group(1)!.toLowerCase();
      final unit = m.group(2)!.toLowerCase();
      final v = q.startsWith('half') ? 0.5 : (q == 'a' || q == 'an') ? 1.0 : double.parse(q);
      if (unit.startsWith('d')) {
        date = DateTime(today.year, today.month, today.day + v.round());
      } else if (unit.startsWith('w')) {
        date = DateTime(today.year, today.month, today.day + 7 * v.round());
      } else if (unit.startsWith('mo')) {
        date = DateTime(today.year, today.month + v.round(), today.day);
      } else {
        absolute = n.add(Duration(minutes: _unitToMinutes(v, unit)));
      }
    });

    // ---- start marker ---------------------------------------------------------------
    if (take(r'\b(?:start(?:s|ing)?|begins?)(?:\s+on)?\b', (_) {})) isStart = true;

    // ---- dates --------------------------------------------------------------------
    const pre = r'(?:(?:on|by|due|before|till|until)\s+)?';
    if (date == null) {
      take('\\b${pre}day\\s+after\\s+tomorrow\\b',
          (_) => date = DateTime(today.year, today.month, today.day + 2));
    }
    if (date == null) {
      take('\\b$pre(today|tod)\\b', (_) => date = today);
    }
    if (date == null) {
      take('\\b$pre(tomorrow|tomorow|tmrw|tmr|tmw)\\b',
          (_) => date = DateTime(today.year, today.month, today.day + 1));
    }
    if (date == null) {
      take(r'\bnext\s+(week|month|year)\b', (m) {
        date = switch (m.group(1)!.toLowerCase()) {
          'week' => DateTime(today.year, today.month, today.day + (8 - today.weekday)),
          'month' => DateTime(today.year, today.month + 1, 1),
          _ => DateTime(today.year + 1, 1, 1),
        };
      });
    }
    if (date == null) {
      take('\\b$pre(?:this\\s+)?weekend\\b', (_) {
        final add = today.weekday >= 6 ? 0 : 6 - today.weekday;
        date = DateTime(today.year, today.month, today.day + add);
      });
    }
    if (date == null) {
      take(r'\b(?:by\s+)?end\s+of\s+(?:the\s+)?(week|month)\b', (m) {
        date = m.group(1)!.toLowerCase() == 'week'
            ? DateTime(today.year, today.month, today.day + (7 - today.weekday))
            : DateTime(today.year, today.month + 1, 0);
      });
    }
    if (date == null) {
      // ISO 2026-12-31
      take(r'\b(\d{4})-(\d{1,2})-(\d{1,2})\b', (m) {
        date = DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
      });
    }
    if (date == null) {
      // 12 Dec [2026] / 12th of December
      take('\\b$pre(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?$_monthRe\\.?(?:,?\\s+(\\d{4}))?\\b', (m) {
        date = _dayMonth(int.parse(m.group(1)!), m.group(2)!, m.group(3), today);
      });
    }
    if (date == null) {
      // Dec 12 [2026]
      take('\\b$pre$_monthRe\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s+(\\d{4}))?\\b', (m) {
        date = _dayMonth(int.parse(m.group(2)!), m.group(1)!, m.group(3), today);
      });
    }
    if (date == null) {
      // 25/12[/2026]  (day first)
      take('\\b$pre(\\d{1,2})/(\\d{1,2})(?:/(\\d{2,4}))?\\b', (m) {
        final d = int.parse(m.group(1)!), mo = int.parse(m.group(2)!);
        if (d > 31 || mo > 12) {
          skip = true;
          return;
        }
        var y = int.tryParse(m.group(3) ?? '') ?? today.year;
        if (y < 100) y += 2000;
        var c = DateTime(y, mo, d);
        if (m.group(3) == null && c.isBefore(today)) c = DateTime(y + 1, mo, d);
        date = c;
      });
    }
    if (date == null && rec == null) {
      // "on the 5th"
      take(r'\bon\s+the\s+(\d{1,2})(?:st|nd|rd|th)\b', (m) {
        final d = int.parse(m.group(1)!);
        var c = DateTime(today.year, today.month, d);
        if (c.isBefore(today)) c = DateTime(today.year, today.month + 1, d);
        date = c;
      });
    }
    if (date == null) {
      // weekday names: full names anywhere, abbreviations only after on/by/next/this
      void setWeekday(String name, bool includeToday) {
        final wd = _wd[name.substring(0, 3).toLowerCase()]!;
        var add = (wd - today.weekday + 7) % 7;
        if (add == 0 && !includeToday) add = 7;
        date = DateTime(today.year, today.month, today.day + add);
      }

      final hit = take('\\b(?:(on|by|due|before|till|until|next|this|coming)\\s+)$_dayRe\\b', (m) {
        setWeekday(m.group(2)!, m.group(1)!.toLowerCase() == 'this');
      });
      if (!hit && rec == null) {
        take('\\b$_fullDayRe\\b', (m) => setWeekday(m.group(1)!, false));
      }
    }

    // ---- assemble -----------------------------------------------------------------
    if (absolute != null) {
      r.dueAt = absolute;
    } else {
      if (date == null && rec != null) {
        final base = time == null ? today : _at(today, time!);
        date = rec!.firstOnOrAfter(base);
        if (time != null && _at(date!, time!).isBefore(n)) {
          date = rec!.next(_at(date!, time!), _at(date!, time!));
        }
      }
      if (date == null && time != null) {
        date = _at(today, time!).isBefore(n) ? today.add(const Duration(days: 1)) : today;
      }
      if (date != null) {
        if (time == null) {
          r.isAllDay = true;
          r.dueAt = DateTime(date!.year, date!.month, date!.day);
        } else if (endTime != null) {
          r.startAt = _at(date!, time!);
          var end = _at(date!, endTime!);
          if (!end.isAfter(r.startAt!)) end = end.add(const Duration(days: 1));
          r.dueAt = end;
          r.effortMinutes ??= end.difference(r.startAt!).inMinutes;
        } else {
          r.dueAt = _at(date!, time!);
        }
      }
    }
    if (isStart && r.dueAt != null && r.startAt == null) {
      r.startAt = r.dueAt;
      r.dueAt = null;
    }
    if (r.startAt != null) r.recognised.add('Start: ${_fmt(r.startAt!, false)}');
    if (r.dueAt != null) r.recognised.add('Due: ${_fmt(r.dueAt!, r.isAllDay)}');

    // ---- title cleanup -------------------------------------------------------------------
    var t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final dangling = RegExp(
        r'(^|\s)(on|at|by|due|for|from|in|every|to|and|the|before|until|till|starts?|@|,|-)$',
        caseSensitive: false);
    while (dangling.hasMatch(t)) {
      t = t.replaceFirst(dangling, '').trim();
    }
    r.title = t.isEmpty ? input.trim() : t;
    return r;
  }

  static int _toMin((int, int) t) => t.$1 * 60 + t.$2;

  static (int, int)? _hm(int h, int m, String? ap) {
    final a = ap?.toLowerCase();
    if (a == 'pm' && h < 12) h += 12;
    if (a == 'am' && h == 12) h = 0;
    if (h > 23 || m > 59) return null;
    return (h, m);
  }

  static DateTime _at(DateTime d, (int, int) t) => DateTime(d.year, d.month, d.day, t.$1, t.$2);

  static DateTime _dayMonth(int day, String month, String? year, DateTime today) {
    final mo = _months[month.substring(0, 3).toLowerCase()]!;
    final y = int.tryParse(year ?? '') ?? today.year;
    var c = DateTime(y, mo, day);
    if (year == null && c.isBefore(today)) c = DateTime(y + 1, mo, day);
    return c;
  }

  static int _unitToMinutes(double v, String unit) {
    final u = unit.toLowerCase();
    if (u.startsWith('h')) return (v * 60).round();
    if (u.startsWith('d')) return (v * 1440).round();
    return v.round();
  }

  static String _fmt(DateTime d, bool allDay) {
    String two(int x) => x.toString().padLeft(2, '0');
    final date = '${d.year}-${two(d.month)}-${two(d.day)}';
    return allDay ? date : '$date ${two(d.hour)}:${two(d.minute)}';
  }
}

String formatMinutes(int mins) {
  if (mins < 60) return '${mins}m';
  final h = mins ~/ 60, m = mins % 60;
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

/// Suggests a list (category) for a title using each list's keywords plus words learned from
/// the user's own past choices.
class CategoryGuesser {
  /// word -> listId -> count
  final Map<String, Map<String, int>> learned;
  CategoryGuesser([Map<String, Map<String, int>>? learned]) : learned = learned ?? {};

  static Iterable<String> _words(String s) => RegExp(r'[\p{L}\p{N}]{3,}', unicode: true)
      .allMatches(s.toLowerCase())
      .map((m) => m.group(0)!);

  String? guess(String title, List<TaskList> lists) {
    final scores = <String, double>{};
    final words = _words(title).toSet();
    for (final l in lists) {
      for (final k in l.keywords) {
        final kw = k.toLowerCase().trim();
        if (kw.isEmpty) continue;
        if (words.contains(kw) || (kw.contains(' ') && title.toLowerCase().contains(kw))) {
          scores[l.id] = (scores[l.id] ?? 0) + 2;
        }
      }
    }
    final valid = lists.map((l) => l.id).toSet();
    for (final w in words) {
      final counts = learned[w];
      if (counts == null) continue;
      final total = counts.values.fold<int>(0, (a, b) => a + b);
      if (total < 2) continue;
      counts.forEach((listId, c) {
        if (valid.contains(listId)) scores[listId] = (scores[listId] ?? 0) + c / total;
      });
    }
    if (scores.isEmpty) return null;
    final best = scores.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return best.value >= 1.0 ? best.key : null;
  }

  void learn(String title, String? listId) {
    if (listId == null) return;
    for (final w in _words(title)) {
      final m = learned.putIfAbsent(w, () => {});
      m[listId] = (m[listId] ?? 0) + 1;
    }
  }
}
