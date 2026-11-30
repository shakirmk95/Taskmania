import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../domain/models.dart';
import '../domain/recurrence.dart';
import '../domain/rules.dart';
import '../domain/smart_parser.dart';
import 'common.dart';
import 'task_editor.dart';

class TaskTile extends StatelessWidget {
  final TaskItem task;
  final bool showList;
  const TaskTile(this.task, {super.key, this.showList = true});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repoOf(context);
    final t = task;
    final cs = Theme.of(context).colorScheme;
    final list = t.listId == null ? null : repo.lists[t.listId];
    final risk = DeadlineRules.risk(t);
    final when = whenLabel(t);
    final done = !t.isOpen;

    final meta = <Widget>[
      if (when.isNotEmpty)
        _Meta(
          icon: risk == Risk.overdue ? Icons.event_busy : Icons.event,
          text: when,
          color: done ? cs.outline : riskColor(risk == Risk.overdue ? risk : Risk.none, cs),
        ),
      if (t.rrule != null)
        _Meta(icon: Icons.repeat, text: Recurrence.tryParse(t.rrule)?.describe() ?? '', color: cs.onSurfaceVariant),
      if (t.effortMinutes != null)
        _Meta(
          icon: t.timerStartedAt != null ? Icons.timer : Icons.hourglass_bottom,
          text: '${formatMinutes(t.liveConsumedMinutes)}/${formatMinutes(t.effortMinutes!)}',
          color: t.timerStartedAt != null ? cs.primary : cs.onSurfaceVariant,
        )
      else if (t.timerStartedAt != null || t.consumedMinutes > 0)
        _Meta(
            icon: t.timerStartedAt != null ? Icons.timer : Icons.timer_outlined,
            text: formatMinutes(t.liveConsumedMinutes),
            color: t.timerStartedAt != null ? cs.primary : cs.onSurfaceVariant),
      if (!done && (risk == Risk.atRisk || risk == Risk.cannotFinish))
        _Meta(
          icon: Icons.warning_amber_rounded,
          text: risk == Risk.cannotFinish ? 'Not enough time' : 'At risk',
          color: riskColor(risk, cs),
        ),
      if (t.subtasks.isNotEmpty)
        _Meta(
          icon: Icons.checklist,
          text: '${t.subtasksDone}/${t.subtasks.length}',
          color: !done && t.subtasksDone == t.subtasks.length ? cs.primary : cs.onSurfaceVariant,
        ),
      if (t.descriptionMd.trim().isNotEmpty) Icon(Icons.notes, size: 14, color: cs.outline),
      if (showList && list != null)
        Row(mainAxisSize: MainAxisSize.min, children: [
          ColorDot(Color(list.color), size: 8),
          const SizedBox(width: 4),
          Text(list.name, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ]),
      for (final tag in t.tags)
        Text('#$tag', style: TextStyle(fontSize: 12, color: cs.primary)),
    ];

    return Dismissible(
      key: ValueKey('task-${t.id}'),
      background: Container(
        color: Colors.green.withValues(alpha: 0.85),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20),
        child: const Icon(Icons.check, color: Colors.white),
      ),
      secondaryBackground: Container(
        color: cs.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          done ? await repo.reopenTask(t) : await completeWithUndo(context, t);
          return false;
        }
        await repo.deleteTask(t);
        if (context.mounted) {
          toast(context, 'Deleted "${t.title}"',
              action: SnackBarAction(
                  label: 'Undo',
                  onPressed: () {
                    t.deleted = false;
                    repo.saveTask(t);
                  }));
        }
        return true;
      },
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 4, right: 12),
        leading: Checkbox(
          value: done,
          shape: const CircleBorder(),
          side: BorderSide(color: priorityColor(t.priority), width: 2),
          activeColor: cs.outline,
          onChanged: (_) => done ? repo.reopenTask(t) : completeWithUndo(context, t),
        ),
        title: Text(
          t.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: done ? TextStyle(decoration: TextDecoration.lineThrough, color: cs.outline) : null,
        ),
        subtitle: meta.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Wrap(spacing: 10, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: meta),
              ),
        trailing: t.priority > 0 ? Icon(Icons.flag, size: 18, color: priorityColor(t.priority)) : null,
        onTap: () => openTaskEditor(context, t),
      ),
    );
  }
}

Future<void> completeWithUndo(BuildContext context, TaskItem t) async {
  final repo = AppScope.repoOf(context);
  final before = t.copy();
  final snapshot = await repo.completeTask(t);
  if (!context.mounted) return;
  toast(context, t.rrule != null ? 'Done — next: ${whenLabel(t)}' : 'Completed "${t.title}"',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          // remove the history snapshot of a recurring task, restore the original state
          if (snapshot != null) await repo.deleteTask(snapshot);
          before.updatedAt = t.updatedAt;
          await repo.saveTask(before);
        },
      ));
}

class _Meta extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;
  const _Meta({required this.icon, required this.text, required this.color});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Text(text, style: TextStyle(fontSize: 12, color: color)),
      ]);
}
