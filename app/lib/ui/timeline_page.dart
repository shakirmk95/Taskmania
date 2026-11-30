import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../domain/models.dart';
import '../domain/rules.dart';
import '../services/calendar_sync.dart';
import 'calendar_widgets.dart';
import 'common.dart';
import 'task_editor.dart';

/// Gantt-style timeline. Bars run from start to due (or are derived from effort).
/// Tap a bar to edit; long-press and drag to reschedule.
class TimelinePage extends StatefulWidget {
  const TimelinePage({super.key});
  @override
  State<TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends State<TimelinePage> {
  double dayWidth = 56; // 56 = month-ish, 160 = week (hour snapping)
  bool groupByList = true;
  final _hScroll = ScrollController();
  static const _rowH = 34.0;
  static const _daysBefore = 7;
  static const _days = 60;

  late final DateTime origin = dayOf(DateTime.now()).subtract(const Duration(days: _daysBefore));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_hScroll.hasClients) _hScroll.jumpTo((_daysBefore - 1) * dayWidth);
    });
  }

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  double _x(DateTime d) => d.difference(origin).inMinutes / 1440 * dayWidth;

  /// Visual extent of a task, or null if it has no dates.
  (DateTime, DateTime)? _span(TaskItem t) {
    final s = t.startAt, d = t.dueAt;
    final effort = Duration(minutes: t.effortMinutes ?? 0);
    if (s == null && d == null) return null;
    if (t.isAllDay) {
      final a = dayOf(s ?? d!);
      final b = dayOf(d ?? s!).add(const Duration(days: 1));
      return (a, b.isAfter(a) ? b : a.add(const Duration(days: 1)));
    }
    if (s != null && d != null && d.isAfter(s)) return (s, d);
    if (d != null) {
      final start = effort > Duration.zero ? d.subtract(effort) : d.subtract(const Duration(hours: 1));
      return (start, d);
    }
    return (s!, s.add(effort > Duration.zero ? effort : const Duration(hours: 1)));
  }

  @override
  Widget build(BuildContext context) => CalendarEventsBuilder(
        from: origin,
        to: origin.add(const Duration(days: _days)),
        builder: _content,
      );

  Widget _content(BuildContext context, List<CalendarEvent> events) {
    final repo = AppScope.repoOf(context);
    final cs = Theme.of(context).colorScheme;
    final tasks = repo.tasks.values.where((t) => t.isOpen && _span(t) != null).toList()
      ..sort((a, b) => _span(a)!.$1.compareTo(_span(b)!.$1));
    final unscheduled = repo.tasks.values.where((t) => t.isOpen && _span(t) == null).length;

    // rows: phone-calendar events (read-only), then optional group headers + tasks
    final rows = <Object>[];
    if (events.isNotEmpty) {
      rows.add('Calendar');
      rows.addAll(events);
    }
    if (groupByList) {
      final groups = <String?, List<TaskItem>>{};
      for (final t in tasks) {
        groups.putIfAbsent(t.listId, () => []).add(t);
      }
      final order = [null, ...repo.sortedLists.map((l) => l.id)];
      for (final id in order) {
        final g = groups[id];
        if (g == null) continue;
        rows.add(id == null ? 'Inbox' : repo.lists[id]?.name ?? '');
        rows.addAll(g);
      }
    } else {
      rows.addAll(tasks);
    }

    final width = _days * dayWidth;
    final now = DateTime.now();

    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          SegmentedButton<double>(
            segments: const [
              ButtonSegment(value: 56, label: Text('Month')),
              ButtonSegment(value: 160, label: Text('Week')),
            ],
            selected: {dayWidth},
            onSelectionChanged: (s) {
              final centerDay = _hScroll.hasClients ? _hScroll.offset / dayWidth : _daysBefore - 1.0;
              setState(() => dayWidth = s.first);
              WidgetsBinding.instance.addPostFrameCallback((_) => _hScroll.jumpTo(centerDay * dayWidth));
            },
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Group by list',
            isSelected: groupByList,
            icon: const Icon(Icons.segment),
            onPressed: () => setState(() => groupByList = !groupByList),
          ),
          IconButton(
            tooltip: 'Jump to today',
            icon: const Icon(Icons.today),
            onPressed: () => _hScroll.animateTo((_daysBefore - 0.5) * dayWidth,
                duration: const Duration(milliseconds: 300), curve: Curves.easeOut),
          ),
        ]),
      ),
      if (tasks.isEmpty && events.isEmpty)
        const Expanded(child: EmptyState(Icons.view_timeline_outlined, 'Tasks with a start or due date appear here'))
      else
        Expanded(
          child: Scrollbar(
            controller: _hScroll,
            child: SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width,
                child: Stack(children: [
                  // weekend shading + today line
                  for (var i = 0; i < _days; i++)
                    if (origin.add(Duration(days: i)).weekday >= 6)
                      Positioned(
                        left: i * dayWidth,
                        top: 0,
                        bottom: 0,
                        width: dayWidth,
                        child: ColoredBox(color: cs.surfaceContainerHighest.withValues(alpha: 0.5)),
                      ),
                  Column(children: [
                    _header(cs),
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: rows.length,
                        itemBuilder: (c, i) {
                          final r = rows[i];
                          if (r is String) {
                            // keep group labels visible while scrolling sideways
                            return AnimatedBuilder(
                              animation: _hScroll,
                              builder: (c, _) => Container(
                                height: 28,
                                alignment: Alignment.centerLeft,
                                padding: EdgeInsets.only(left: (_hScroll.hasClients ? _hScroll.offset : 0) + 8),
                                child: Text(r, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
                              ),
                            );
                          }
                          if (r is CalendarEvent) return _eventBar(r, cs);
                          return _bar(r as TaskItem, cs);
                        },
                      ),
                    ),
                  ]),
                  Positioned(
                    left: _x(now),
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(child: Container(width: 2, color: cs.error.withValues(alpha: 0.7))),
                  ),
                ]),
              ),
            ),
          ),
        ),
      if (unscheduled > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 80),
          child: Text('$unscheduled task(s) without dates are not shown',
              style: TextStyle(fontSize: 12, color: cs.outline)),
        ),
    ]);
  }

  Widget _header(ColorScheme cs) => SizedBox(
        height: 40,
        child: Row(children: [
          for (var i = 0; i < _days; i++)
            Builder(builder: (c) {
              final d = origin.add(Duration(days: i));
              final isToday = d == dayOf(DateTime.now());
              return Container(
                width: dayWidth,
                decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 0.5))),
                alignment: Alignment.center,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(
                    dayWidth > 100 ? DateFormat('EEE').format(d) : DateFormat('E').format(d).substring(0, 1),
                    style: TextStyle(fontSize: 10, color: isToday ? cs.error : cs.outline),
                  ),
                  Text(
                    d.day == 1 || i == 0 ? DateFormat('d MMM').format(d) : '${d.day}',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: isToday ? FontWeight.bold : FontWeight.normal,
                        color: isToday ? cs.error : null),
                  ),
                ]),
              );
            }),
        ]),
      );

  /// A read-only bar for a phone-calendar event; tap opens it in the calendar app.
  Widget _eventBar(CalendarEvent e, ColorScheme cs) {
    final left = _x(e.begin);
    final w = (_x(e.end) - left).clamp(8.0, double.infinity);
    final color = Color(e.color);
    return SizedBox(
      height: _rowH,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: left,
          top: 5,
          height: _rowH - 10,
          width: w,
          child: GestureDetector(
            onTap: () => CalendarSync.open(e),
            child: Container(
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: color.withValues(alpha: 0.6)),
              ),
            ),
          ),
        ),
        Positioned(
          left: left + 6,
          top: 0,
          height: _rowH,
          child: IgnorePointer(
            child: Center(
              child: Row(children: [
                Icon(Icons.event_outlined, size: 13, color: cs.outline),
                const SizedBox(width: 4),
                Text(e.title, maxLines: 1, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _bar(TaskItem t, ColorScheme cs) {
    final repo = AppScope.repoOf(context);
    final (a, b) = _span(t)!;
    final left = _x(a);
    final w = (_x(b) - left).clamp(8.0, double.infinity);
    final color = t.listId != null ? Color(repo.lists[t.listId]?.color ?? 0xFF4A90E2) : cs.primary;
    final risk = DeadlineRules.risk(t);
    final progress = t.effortMinutes != null && t.effortMinutes! > 0
        ? (t.liveConsumedMinutes / t.effortMinutes!).clamp(0.0, 1.0)
        : 0.0;
    return SizedBox(
      height: _rowH,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: left,
          top: 5,
          height: _rowH - 10,
          child: _DraggableBar(
            width: w,
            dayWidth: dayWidth,
            onTap: () => openTaskEditor(context, t),
            onMoved: (minutes) {
              final d = Duration(minutes: minutes);
              if (d == Duration.zero) return;
              t.startAt = t.startAt?.add(d);
              t.dueAt = t.dueAt?.add(d);
              repo.saveTask(t);
            },
            child: Container(
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: risk == Risk.none ? color : riskColor(risk, cs),
                  width: risk == Risk.none ? 1 : 2,
                ),
              ),
              child: Stack(children: [
                FractionallySizedBox(
                  widthFactor: progress,
                  child: Container(
                    decoration: BoxDecoration(color: color.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(6)),
                  ),
                ),
              ]),
            ),
          ),
        ),
        // label (may overflow to the right of short bars)
        Positioned(
          left: left + 6,
          top: 0,
          height: _rowH,
          child: IgnorePointer(
            child: Center(
              child: Text(
                t.title,
                maxLines: 1,
                style: TextStyle(fontSize: 12, color: cs.onSurface, fontWeight: FontWeight.w500),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _DraggableBar extends StatefulWidget {
  final double width;
  final double dayWidth;
  final VoidCallback onTap;
  final ValueChanged<int> onMoved;
  final Widget child;
  const _DraggableBar({
    required this.width,
    required this.dayWidth,
    required this.onTap,
    required this.onMoved,
    required this.child,
  });
  @override
  State<_DraggableBar> createState() => _DraggableBarState();
}

class _DraggableBarState extends State<_DraggableBar> {
  double dx = 0;

  int get _snap => widget.dayWidth >= 150 ? 60 : 1440;

  int _minutes(double px) {
    final raw = px / widget.dayWidth * 1440;
    return (raw / _snap).round() * _snap;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onLongPressMoveUpdate: (d) => setState(() => dx = d.offsetFromOrigin.dx),
      onLongPressEnd: (_) {
        final m = _minutes(dx);
        setState(() => dx = 0);
        widget.onMoved(m);
      },
      child: Transform.translate(
        offset: Offset(dx, 0),
        child: SizedBox(width: widget.width, child: widget.child),
      ),
    );
  }
}
