/// Minimal RFC 5545 RRULE subset: FREQ, INTERVAL, BYDAY (weekly), BYMONTHDAY, COUNT-less.
/// Stored as e.g. `FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE`.
enum Freq { daily, weekly, monthly, yearly }

const _dayCodes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
const _dayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

class Recurrence {
  final Freq freq;
  final int interval;

  /// ISO weekdays 1 (Mon) .. 7 (Sun), only for weekly.
  final List<int> byDay;

  /// Day of month for monthly rules.
  final int? byMonthDay;

  const Recurrence(this.freq, {this.interval = 1, this.byDay = const [], this.byMonthDay});

  static Recurrence? tryParse(String? rule) {
    if (rule == null || rule.trim().isEmpty) return null;
    final parts = <String, String>{};
    for (final p in rule.replaceFirst('RRULE:', '').split(';')) {
      final kv = p.split('=');
      if (kv.length == 2) parts[kv[0].trim().toUpperCase()] = kv[1].trim().toUpperCase();
    }
    final f = switch (parts['FREQ']) {
      'DAILY' => Freq.daily,
      'WEEKLY' => Freq.weekly,
      'MONTHLY' => Freq.monthly,
      'YEARLY' => Freq.yearly,
      _ => null,
    };
    if (f == null) return null;
    final days = (parts['BYDAY'] ?? '')
        .split(',')
        .map((d) => _dayCodes.indexOf(d) + 1)
        .where((d) => d > 0)
        .toList()
      ..sort();
    return Recurrence(
      f,
      interval: int.tryParse(parts['INTERVAL'] ?? '') ?? 1,
      byDay: days,
      byMonthDay: int.tryParse(parts['BYMONTHDAY'] ?? ''),
    );
  }

  @override
  String toString() {
    final b = StringBuffer('FREQ=${freq.name.toUpperCase()}');
    if (interval != 1) b.write(';INTERVAL=$interval');
    if (byDay.isNotEmpty) b.write(';BYDAY=${byDay.map((d) => _dayCodes[d - 1]).join(',')}');
    if (byMonthDay != null) b.write(';BYMONTHDAY=$byMonthDay');
    return b.toString();
  }

  String describe() {
    final n = interval;
    switch (freq) {
      case Freq.daily:
        return n == 1 ? 'Daily' : 'Every $n days';
      case Freq.weekly:
        final days = byDay.map((d) => _dayShort[d - 1]).join(', ');
        if (byDay.length == 5 && byDay.every((d) => d <= 5) && n == 1) return 'Every weekday';
        final base = n == 1 ? 'Weekly' : 'Every $n weeks';
        return days.isEmpty ? base : '$base on $days';
      case Freq.monthly:
        final base = n == 1 ? 'Monthly' : 'Every $n months';
        return byMonthDay == null ? base : '$base on day $byMonthDay';
      case Freq.yearly:
        return n == 1 ? 'Yearly' : 'Every $n years';
    }
  }

  /// First occurrence strictly after [after], keeping the wall-clock time of [anchor].
  /// [anchor] is the series' reference occurrence (usually the current due date).
  DateTime next(DateTime after, DateTime anchor) {
    DateTime at(int y, int m, int d) {
      final last = DateTime(y, m + 1, 0).day;
      return DateTime(y, m, d > last ? last : d, anchor.hour, anchor.minute);
    }

    // Day arithmetic that rolls over month ends (no clamping) – for daily/weekly steps.
    DateTime plusDays(DateTime d, int k) => DateTime(d.year, d.month, d.day + k, anchor.hour, anchor.minute);

    switch (freq) {
      case Freq.daily:
        final d = plusDays(anchor, 0);
        if (d.isAfter(after)) {
          // anchor itself is in the future – step forward from anchor anyway
          return plusDays(d, interval);
        }
        final days = _daysBetween(d, after);
        var k = (days ~/ interval) * interval;
        for (var guard = 0; guard < 10000; guard++) {
          final c = plusDays(d, k);
          if (c.isAfter(after)) return c;
          k += interval;
        }
        return plusDays(after, interval);
      case Freq.weekly:
        final days = byDay.isEmpty ? [anchor.weekday] : byDay;
        final anchorWeek = _mondayOf(anchor);
        var c = DateTime(after.year, after.month, after.day);
        for (var i = 0; i < 7 * interval * 60; i++) {
          final cand = plusDays(c, 0);
          final weekIdx = _daysBetween(anchorWeek, _mondayOf(cand)) ~/ 7;
          if (weekIdx >= 0 &&
              weekIdx % interval == 0 &&
              days.contains(cand.weekday) &&
              cand.isAfter(after) &&
              cand.isAfter(anchor)) {
            return cand;
          }
          c = DateTime(c.year, c.month, c.day + 1);
        }
        return plusDays(after, 7 * interval);
      case Freq.monthly:
        final dom = byMonthDay ?? anchor.day;
        for (var k = 1; k < 1200; k++) {
          final cand = at(anchor.year, anchor.month + k * interval, dom);
          if (cand.isAfter(after)) return cand;
        }
        return at(after.year, after.month + 1, dom);
      case Freq.yearly:
        for (var k = 1; k < 200; k++) {
          final cand = at(anchor.year + k * interval, anchor.month, anchor.day);
          if (cand.isAfter(after)) return cand;
        }
        return at(after.year + 1, anchor.month, anchor.day);
    }
  }

  /// First occurrence on/after [from] (used when the user types "every monday" without a date).
  DateTime firstOnOrAfter(DateTime from) {
    final day = DateTime(from.year, from.month, from.day, from.hour, from.minute);
    switch (freq) {
      case Freq.daily:
      case Freq.yearly:
        return day;
      case Freq.weekly:
        if (byDay.isEmpty) return day;
        for (var i = 0; i < 7; i++) {
          final c = DateTime(day.year, day.month, day.day + i, day.hour, day.minute);
          if (byDay.contains(c.weekday)) return c;
        }
        return day;
      case Freq.monthly:
        final dom = byMonthDay ?? day.day;
        var c = DateTime(day.year, day.month, dom, day.hour, day.minute);
        if (c.isBefore(DateTime(day.year, day.month, day.day))) {
          c = DateTime(day.year, day.month + 1, dom, day.hour, day.minute);
        }
        return c;
    }
  }

  static DateTime _mondayOf(DateTime d) => DateTime(d.year, d.month, d.day - (d.weekday - 1));
  static int _daysBetween(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
}
