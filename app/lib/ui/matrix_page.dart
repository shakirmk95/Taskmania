import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../domain/models.dart';
import '../domain/rules.dart';
import 'common.dart';
import 'home_page.dart' show compareTasks;
import 'task_editor.dart';
import 'task_tile.dart' show completeWithUndo;

/// Eisenhower matrix. Long-press a task and drag it to another quadrant to pin it there.
class MatrixPage extends StatelessWidget {
  const MatrixPage({super.key});

  static const _meta = [
    (1, 'Do first', 'Urgent & important', Color(0xFFE5484D)),
    (2, 'Schedule', 'Important, not urgent', Color(0xFFF5A623)),
    (3, 'Delegate', 'Urgent, not important', Color(0xFF4A90E2)),
    (4, 'Later', 'Neither', Color(0xFF8E8E93)),
  ];

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final repo = scope.session.repo;
    final rules = scope.settings.rules;
    final byQ = {1: <TaskItem>[], 2: <TaskItem>[], 3: <TaskItem>[], 4: <TaskItem>[]};
    for (final t in repo.tasks.values.where((t) => t.isOpen)) {
      byQ[DeadlineRules.quadrant(t, rules)]!.add(t);
    }
    for (final l in byQ.values) {
      l.sort(compareTasks);
    }

    Widget cell(int i) {
      final (q, title, sub, color) = _meta[i];
      return Expanded(
        child: DragTarget<TaskItem>(
          onAcceptWithDetails: (d) {
            final t = d.data;
            t.quadrantOverride = q;
            repo.saveTask(t);
          },
          builder: (context, cand, _) => Card(
            margin: const EdgeInsets.all(4),
            color: cand.isNotEmpty ? color.withValues(alpha: 0.18) : null,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: color.withValues(alpha: 0.5)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                child: Row(children: [
                  Text('Q$q', style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(sub, style: Theme.of(context).textTheme.labelSmall),
                    ]),
                  ),
                  Text('${byQ[q]!.length}', style: TextStyle(color: color)),
                ]),
              ),
              const Divider(height: 1),
              Expanded(
                child: byQ[q]!.isEmpty
                    ? Center(child: Text('—', style: TextStyle(color: Theme.of(context).colorScheme.outline)))
                    : ListView(padding: EdgeInsets.zero, children: [
                        for (final t in byQ[q]!)
                          LongPressDraggable<TaskItem>(
                            data: t,
                            feedback: Material(
                              elevation: 6,
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(t.title),
                              ),
                            ),
                            childWhenDragging: Opacity(opacity: 0.3, child: _MiniTask(t)),
                            child: _MiniTask(t),
                          ),
                      ]),
              ),
            ]),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 88),
      child: Column(children: [
        Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [cell(0), cell(1)])),
        Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [cell(2), cell(3)])),
      ]),
    );
  }
}

class _MiniTask extends StatelessWidget {
  final TaskItem t;
  const _MiniTask(this.t);
  @override
  Widget build(BuildContext context) {
    final when = whenLabel(t);
    return InkWell(
      onTap: () => openTaskEditor(context, t),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 32,
            height: 32,
            child: Checkbox(
              value: false,
              shape: const CircleBorder(),
              visualDensity: VisualDensity.compact,
              side: BorderSide(color: priorityColor(t.priority), width: 2),
              onChanged: (_) => completeWithUndo(context, t),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                if (when.isNotEmpty)
                  Text(when,
                      style: TextStyle(
                          fontSize: 11,
                          color: DeadlineRules.risk(t) == Risk.overdue
                              ? Theme.of(context).colorScheme.error
                              : Theme.of(context).colorScheme.outline)),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
