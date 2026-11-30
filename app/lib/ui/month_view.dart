import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../domain/month_plan.dart';
import '../services/calendar_sync.dart';
import 'calendar_widgets.dart';
import 'common.dart';
import 'quick_add.dart';
import 'task_editor.dart';
import 'task_tile.dart';

/// Month grid with markers per day, and the selected day's tasks and calendar events below.
/// Swipe sideways to change month.
class MonthView extends StatefulWidget {
  const MonthView({super.key});
  @override
  State<MonthView> createState() => _MonthViewState();
}

class _MonthViewState extends State<MonthView> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selected = dayOf(DateTime.now());

  void _go(int months) => setState(() {
        _month = DateTime(_month.year, _month.month + months);
        // keep the selection inside the visible month
        final last = DateTime(_month.year, _month.month + 1, 0).day;
        _selected = DateTime(_month.year, _month.month, _selected.day.clamp(1, last));
      });

  void _today() => setState(() {
        final now = DateTime.now();
        _month = DateTime(now.year, now.month);
        _selected = dayOf(now);
      });

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repoOf(context);
    // DateTime.weekday is 1 (Mon)..7 (Sun); MaterialLocalizations uses 0 (Sun)..6.
    final firstIdx = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    final firstWeekday = firstIdx == 0 ? DateTime.sunday : firstIdx;
    final (from, to) = MonthPlan.gridRange(_month, firstWeekday);
    final plan = MonthPlan.build(repo.tasks.values, from, to);

    return CalendarEventsBuilder(
      from: from,
      to: to,
      builder: (context, events) {
        final byDay = <DateTime, List<CalendarEvent>>{};
        for (final e in events) {
          // all-day ends are exclusive midnights; timed events count on every day they touch
          final last = e.allDay ? e.end.subtract(const Duration(days: 1)) : e.end.subtract(const Duration(microseconds: 1));
          for (var d = dayOf(e.begin); !d.isAfter(dayOf(last.isBefore(e.begin) ? e.begin : last)); d = DateTime(d.year, d.month, d.day + 1)) {
            byDay.putIfAbsent(d, () => []).add(e);
          }
        }
        return LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 900;
          final grid = _grid(context, from, to, firstWeekday, plan, byDay, wide);
          final day = _dayList(context, plan[_selected] ?? const [], byDay[_selected] ?? const []);
          if (wide) {
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 3, child: grid),
              const VerticalDivider(width: 1),
              SizedBox(width: 360, child: day),
            ]);
          }
          return Column(children: [grid, const Divider(height: 1), Expanded(child: day)]);
        });
      },
    );
  }

  Widget _grid(BuildContext context, DateTime from, DateTime to, int firstWeekday,
      Map<DateTime, List<DayEntry>> plan, Map<DateTime, List<CalendarEvent>> events, bool wide) {
    final cs = Theme.of(context).colorScheme;
    final today = dayOf(DateTime.now());
    final days = <DateTime>[
      for (var d = from; d.isBefore(to); d = DateTime(d.year, d.month, d.day + 1)) d,
    ];
    final weekdayNames = [for (var i = 0; i < 7; i++) DateFormat.E().format(days[i])];

    Widget cell(DateTime d) {
      final inMonth = d.month == _month.month;
      final entries = plan[d] ?? const <DayEntry>[];
      final evs = events[d] ?? const <CalendarEvent>[];
      final selected = d == _selected;
      final isToday = d == today;
      final open = entries.where((e) => e.task.isOpen).toList();
      final markers = <Color>[
        for (final e in open) e.task.priority > 0 ? priorityColor(e.task.priority) : cs.primary,
        for (final e in evs) Color(e.color),
      ];
      return InkWell(
        onTap: () => setState(() => _selected = d),
        onDoubleTap: () => showQuickAdd(context, defaultDue: d),
        child: Container(
          margin: const EdgeInsets.all(1),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: isToday ? BoxDecoration(color: cs.primary, shape: BoxShape.circle) : null,
              child: Text(
                '${d.day}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isToday || selected ? FontWeight.bold : null,
                  color: isToday ? cs.onPrimary : (inMonth ? cs.onSurface : cs.outline.withValues(alpha: 0.6)),
                ),
              ),
            ),
            if (wide) ...[
              for (final e in open.take(3))
                Text(e.task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: inMonth ? cs.onSurface : cs.outline)),
              for (final e in evs.take(open.length >= 3 ? 0 : 3 - open.length))
                Text(e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: Color(e.color))),
              if (open.length + evs.length > 3)
                Text('+${open.length + evs.length - 3}', style: TextStyle(fontSize: 10, color: cs.outline)),
            ] else if (markers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (final c in markers.take(3))
                    Container(
                      width: 5,
                      height: 5,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                    ),
                  if (markers.length > 3) Text('+', style: TextStyle(fontSize: 9, height: 0.8, color: cs.outline)),
                ]),
              ),
          ]),
        ),
      );
    }

    final rows = days.length ~/ 7;
    return GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() > 200) _go(v < 0 ? 1 : -1);
      },
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
          child: Row(children: [
            Text(DateFormat.yMMMM().format(_month), style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            TextButton(onPressed: _today, child: const Text('Today')),
            IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => _go(-1)),
            IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), onPressed: () => _go(1)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(children: [
            for (final n in weekdayNames)
              Expanded(
                child: Center(
                  child: Text(n, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
          child: Column(children: [
            for (var r = 0; r < rows; r++)
              SizedBox(
                height: wide ? 96 : 48,
                child: Row(children: [
                  for (var c = 0; c < 7; c++) Expanded(child: cell(days[r * 7 + c])),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _dayList(BuildContext context, List<DayEntry> entries, List<CalendarEvent> events) {
    final cs = Theme.of(context).colorScheme;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
      child: Row(children: [
        Text(
            switch (relativeDay(_selected)) {
              final r && ('Today' || 'Tomorrow' || 'Yesterday') => '$r · ${DateFormat.MMMEd().format(_selected)}',
              _ => DateFormat.yMMMEd().format(_selected),
            },
            style: Theme.of(context).textTheme.titleSmall),
        const Spacer(),
        TextButton.icon(
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add'),
          onPressed: () => showQuickAdd(context, defaultDue: _selected),
        ),
      ]),
    );
    if (entries.isEmpty && events.isEmpty) {
      return Column(children: [
        header,
        Expanded(child: EmptyState(Icons.event_available, 'Nothing on this day')),
      ]);
    }
    return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
      header,
      for (final e in entries)
        if (e.projected)
          ListTile(
            leading: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Icon(Icons.repeat, size: 20, color: cs.outline),
            ),
            title: Text(e.task.title, style: TextStyle(color: cs.onSurfaceVariant)),
            subtitle: Text(e.task.isAllDay ? 'Repeats · all day' : 'Repeats · ${hm(e.when)}'),
            onTap: () => openTaskEditor(context, e.task),
          )
        else
          TaskTile(e.task),
      for (final ev in events) CalendarEventTile(ev),
    ]);
  }
}
