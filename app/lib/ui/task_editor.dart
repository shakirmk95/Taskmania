import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/repository.dart';
import '../domain/models.dart';
import '../domain/recurrence.dart';
import '../domain/rules.dart';
import '../domain/smart_parser.dart';
import 'common.dart';
import 'markdown.dart';
import 'subtasks_editor.dart';

Future<void> openTaskEditor(BuildContext context, TaskItem t) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TaskEditorPage(task: t.copy())),
    );

class TaskEditorPage extends StatefulWidget {
  final TaskItem task;
  const TaskEditorPage({super.key, required this.task});
  @override
  State<TaskEditorPage> createState() => _TaskEditorPageState();
}

class _TaskEditorPageState extends State<TaskEditorPage> {
  late TaskItem t = widget.task;
  late final _title = TextEditingController(text: t.title);
  final _tag = TextEditingController();
  bool _dirty = false;
  bool _deleted = false;
  Timer? _tick;
  late Repository repo = AppScope.repoOf(context);

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (t.timerStartedAt != null && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _title.dispose();
    _tag.dispose();
    super.dispose();
  }

  void _set(VoidCallback f) => setState(() {
        f();
        _dirty = true;
      });

  Future<void> _save() async {
    if (_deleted || !_dirty) return;
    final title = _title.text.trim();
    if (title.isEmpty) return;
    final listChanged = repo.tasks[t.id]?.listId != t.listId;
    t.title = title;
    await repo.saveTask(t, learn: listChanged);
    _dirty = false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lists = repo.sortedLists;
    final rec = Recurrence.tryParse(t.rrule);
    final risk = DeadlineRules.risk(t);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _save();
      },
      child: Scaffold(
        appBar: AppBar(
          actions: [
            IconButton(
              tooltip: t.isOpen ? 'Mark done' : 'Reopen',
              icon: Icon(t.isOpen ? Icons.check_circle_outline : Icons.replay),
              onPressed: () async {
                t.title = _title.text.trim().isEmpty ? t.title : _title.text.trim();
                if (t.isOpen) {
                  await repo.completeTask(t);
                } else {
                  await repo.reopenTask(t);
                }
                _dirty = false;
                if (context.mounted) Navigator.pop(context);
              },
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'delete' && await confirm(context, 'Delete this task?')) {
                  _deleted = true;
                  await repo.deleteTask(t);
                  if (context.mounted) Navigator.pop(context);
                } else if (v == 'duplicate') {
                  final c = TaskItem.fromJson({...t.toJson(), 'id': newId(), 'title': '${_title.text} (copy)'});
                  await repo.saveTask(c);
                  if (context.mounted) toast(context, 'Duplicated');
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            TextField(
              controller: _title,
              onChanged: (_) => _dirty = true,
              style: Theme.of(context).textTheme.titleLarge,
              maxLines: null,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'What needs to be done?', border: InputBorder.none),
            ),
            Wrap(spacing: 8, runSpacing: 8, children: [
              // list
              MenuAnchor(
                builder: (c, ctl, _) => ActionChip(
                  avatar: t.listId == null
                      ? const Icon(Icons.inbox, size: 18)
                      : ColorDot(Color(repo.lists[t.listId]?.color ?? 0xFF888888)),
                  label: Text(repo.lists[t.listId]?.name ?? 'Inbox'),
                  onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
                ),
                menuChildren: [
                  MenuItemButton(
                      leadingIcon: const Icon(Icons.inbox), onPressed: () => _set(() => t.listId = null), child: const Text('Inbox')),
                  for (final l in lists)
                    MenuItemButton(
                      leadingIcon: ColorDot(Color(l.color)),
                      onPressed: () => _set(() => t.listId = l.id),
                      child: Text(l.name),
                    ),
                ],
              ),
              // priority
              MenuAnchor(
                builder: (c, ctl, _) => ActionChip(
                  avatar: Icon(Icons.flag, size: 18, color: priorityColor(t.priority)),
                  label: Text(priorityNames[t.priority]),
                  onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
                ),
                menuChildren: [
                  for (var p = 3; p >= 0; p--)
                    MenuItemButton(
                      leadingIcon: Icon(Icons.flag, color: priorityColor(p)),
                      onPressed: () => _set(() => t.priority = p),
                      child: Text(priorityNames[p]),
                    ),
                ],
              ),
              // eisenhower override
              MenuAnchor(
                builder: (c, ctl, _) => ActionChip(
                  avatar: const Icon(Icons.grid_view, size: 18),
                  label: Text(t.quadrantOverride == null ? 'Matrix: auto' : 'Q${t.quadrantOverride}'),
                  onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
                ),
                menuChildren: [
                  MenuItemButton(onPressed: () => _set(() => t.quadrantOverride = null), child: const Text('Automatic')),
                  for (final (q, name) in const [
                    (1, 'Q1 · Urgent & important'),
                    (2, 'Q2 · Important, not urgent'),
                    (3, 'Q3 · Urgent, not important'),
                    (4, 'Q4 · Neither'),
                  ])
                    MenuItemButton(onPressed: () => _set(() => t.quadrantOverride = q), child: Text(name)),
                ],
              ),
            ]),
            const SizedBox(height: 8),
            _section(t.subtasks.isEmpty ? 'Subtasks' : 'Subtasks  ${t.subtasksDone}/${t.subtasks.length}'),
            SubtasksEditor(subtasks: t.subtasks, onChanged: () => _set(() {})),
            _section('Schedule'),
            _dateRow(Icons.play_circle_outline, 'Start', t.startAt, (d) => _set(() => t.startAt = d)),
            _dateRow(Icons.flag_outlined, 'Due', t.dueAt, (d) => _set(() => t.dueAt = d)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.wb_sunny_outlined),
              title: const Text('All day'),
              value: t.isAllDay,
              onChanged: (v) => _set(() {
                t.isAllDay = v;
                if (v) {
                  if (t.dueAt != null) t.dueAt = dayOf(t.dueAt!);
                  if (t.startAt != null) t.startAt = dayOf(t.startAt!);
                }
              }),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.repeat),
              title: Text(rec?.describe() ?? 'Does not repeat'),
              subtitle: rec == null ? null : Text(t.repeatFrom == 'completion' ? 'Repeats from completion date' : 'Repeats from due date'),
              trailing: rec == null
                  ? null
                  : IconButton(icon: const Icon(Icons.close), onPressed: () => _set(() => t.rrule = null)),
              onTap: _pickRepeat,
            ),
            _section('Reminders'),
            for (final r in t.reminders)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_active_outlined),
                title: Text(r.describe()),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => _set(() => t.reminders.remove(r))),
              ),
            if (t.reminders.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  t.dueAt == null ? 'Set a due date to get reminders.' : 'Default: notified at the due time.',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            Wrap(spacing: 8, children: [
              ActionChip(avatar: const Icon(Icons.add_alert, size: 18), label: const Text('Add reminder'), onPressed: _addReminder),
              MenuAnchor(
                builder: (c, ctl, _) => ActionChip(
                  avatar: const Icon(Icons.repeat_one, size: 18),
                  label: Text(t.nagEveryMin == null ? 'Repeat reminder: off' : 'Repeat every ${t.nagEveryMin} min'),
                  onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
                ),
                menuChildren: [
                  MenuItemButton(onPressed: () => _set(() => t.nagEveryMin = null), child: const Text('Off')),
                  for (final m in const [5, 10, 15, 30, 60])
                    MenuItemButton(onPressed: () => _set(() => t.nagEveryMin = m), child: Text('Every $m min (until done)')),
                ],
              ),
            ]),
            _section('Time tracking'),
            Row(children: [
              Expanded(
                child: _kv('Effort', t.effortMinutes == null ? 'Not set' : formatMinutes(t.effortMinutes!), () async {
                  final m = await pickMinutes(context, 'Estimated effort', t.effortMinutes);
                  if (m != null) _set(() => t.effortMinutes = m < 0 ? null : m);
                }),
              ),
              Expanded(
                child: _kv('Spent', formatMinutes(t.liveConsumedMinutes), () async {
                  final m = await pickMinutes(context, 'Time spent', t.consumedMinutes);
                  if (m != null) _set(() => t.consumedMinutes = m < 0 ? 0 : m);
                }),
              ),
              FilledButton.tonalIcon(
                onPressed: () async {
                  t.title = _title.text.trim().isEmpty ? t.title : _title.text.trim();
                  t.timerStartedAt == null ? await repo.startTimer(t) : await repo.stopTimer(t);
                  setState(() => _dirty = false);
                },
                icon: Icon(t.timerStartedAt == null ? Icons.play_arrow : Icons.stop),
                label: Text(t.timerStartedAt == null ? 'Start' : 'Stop'),
              ),
            ]),
            if (t.effortMinutes != null && t.effortMinutes! > 0) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: (t.liveConsumedMinutes / t.effortMinutes!).clamp(0.0, 1.0),
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
              ),
            ],
            if (risk == Risk.atRisk || risk == Risk.cannotFinish)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  Icon(Icons.warning_amber_rounded, color: riskColor(risk, cs), size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${formatMinutes(t.remainingEffortMinutes!)} of work left, '
                      '${formatMinutes(t.dueAt!.difference(DateTime.now()).inMinutes.clamp(0, 1 << 30))} until due',
                      style: TextStyle(color: riskColor(risk, cs)),
                    ),
                  ),
                ]),
              ),
            _section('Tags'),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final tag in t.tags)
                InputChip(label: Text('#$tag'), onDeleted: () => _set(() => t.tags.remove(tag))),
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _tag,
                  decoration: const InputDecoration(hintText: 'Add tag', isDense: true, prefixText: '#'),
                  onSubmitted: (v) {
                    final s = v.trim().replaceAll('#', '');
                    if (s.isNotEmpty && !t.tags.contains(s)) _set(() => t.tags.add(s));
                    _tag.clear();
                  },
                ),
              ),
            ]),
            _section('Description'),
            MarkdownEditor(
              initial: t.descriptionMd,
              startInPreview: true,
              onChanged: (v) {
                t.descriptionMd = v;
                _dirty = true;
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String s) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 4),
        child: Text(s.toUpperCase(),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.primary, letterSpacing: 1.1)),
      );

  Widget _kv(String k, String v, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k, style: Theme.of(context).textTheme.labelSmall),
            Text(v, style: Theme.of(context).textTheme.titleMedium),
          ]),
        ),
      );

  Widget _dateRow(IconData icon, String label, DateTime? value, ValueChanged<DateTime?> set) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(value == null
            ? 'No $label date'
            : '$label: ${relativeDay(value)}${t.isAllDay ? '' : ', ${hm(value)}'}'),
        trailing: value == null ? null : IconButton(icon: const Icon(Icons.close), onPressed: () => set(null)),
        onTap: () async {
          final d = await pickDateTime(context, value, withTime: !t.isAllDay);
          if (d != null) set(d);
        },
      );

  Future<void> _addReminder() async {
    final opts = <Reminder>[
      const Reminder(ReminderAnchor.due, 0),
      const Reminder(ReminderAnchor.due, -5),
      const Reminder(ReminderAnchor.due, -15),
      const Reminder(ReminderAnchor.due, -30),
      const Reminder(ReminderAnchor.due, -60),
      const Reminder(ReminderAnchor.due, -1440),
      if (t.startAt != null) ...const [
        Reminder(ReminderAnchor.start, 0),
        Reminder(ReminderAnchor.start, -10),
        Reminder(ReminderAnchor.start, -30),
      ],
    ];
    final r = await showModalBottomSheet<Reminder>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final o in opts)
            ListTile(title: Text(o.describe()), enabled: !t.reminders.contains(o), onTap: () => Navigator.pop(c, o)),
          ListTile(
            leading: const Icon(Icons.edit),
            title: const Text('Custom (before due)…'),
            onTap: () async {
              final m = await pickMinutes(c, 'Remind how long before due?', null);
              if (c.mounted) Navigator.pop(c, m == null || m < 0 ? null : Reminder(ReminderAnchor.due, -m));
            },
          ),
        ]),
      ),
    );
    if (r != null && !t.reminders.contains(r)) _set(() => t.reminders.add(r));
  }

  Future<void> _pickRepeat() async {
    final due = t.dueAt ?? DateTime.now();
    final presets = <(String, Recurrence)>[
      ('Daily', const Recurrence(Freq.daily)),
      ('Every weekday (Mon–Fri)', const Recurrence(Freq.weekly, byDay: [1, 2, 3, 4, 5])),
      ('Weekly on ${relativeDay(due) == 'Today' ? 'this day' : _wdName(due.weekday)}', Recurrence(Freq.weekly, byDay: [due.weekday])),
      ('Monthly on day ${due.day}', Recurrence(Freq.monthly, byMonthDay: due.day)),
      ('Yearly', const Recurrence(Freq.yearly)),
    ];
    final result = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (name, r) in presets) ListTile(title: Text(name), onTap: () => Navigator.pop(c, r)),
          ListTile(leading: const Icon(Icons.tune), title: const Text('Custom…'), onTap: () => Navigator.pop(c, 'custom')),
          SwitchListTile(
            title: const Text('Repeat from completion date'),
            subtitle: const Text('e.g. "water plants 3 days after I last did it"'),
            value: t.repeatFrom == 'completion',
            onChanged: (v) {
              _set(() => t.repeatFrom = v ? 'completion' : 'due');
              Navigator.pop(c);
            },
          ),
        ]),
      ),
    );
    if (!mounted) return;
    Recurrence? r = result is Recurrence ? result : null;
    if (result == 'custom') r = await _customRepeat(Recurrence.tryParse(t.rrule));
    if (r != null) {
      final rr = r;
      _set(() {
        t.rrule = rr.toString();
        t.dueAt ??= rr.firstOnOrAfter(DateTime.now());
        if (t.dueAt != null && t.reminders.isEmpty && !t.isAllDay) {
          t.reminders.add(const Reminder(ReminderAnchor.due, 0));
        }
      });
    }
  }

  Future<Recurrence?> _customRepeat(Recurrence? init) async {
    var freq = init?.freq ?? Freq.weekly;
    var interval = init?.interval ?? 1;
    final days = {...?init?.byDay};
    return showDialog<Recurrence>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('Custom repeat'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Text('Every '),
              SizedBox(
                width: 48,
                child: TextFormField(
                  initialValue: '$interval',
                  keyboardType: TextInputType.number,
                  onChanged: (v) => interval = int.tryParse(v)?.clamp(1, 999) ?? 1,
                ),
              ),
              const SizedBox(width: 8),
              DropdownButton<Freq>(
                value: freq,
                onChanged: (f) => setS(() => freq = f!),
                items: const [
                  DropdownMenuItem(value: Freq.daily, child: Text('day(s)')),
                  DropdownMenuItem(value: Freq.weekly, child: Text('week(s)')),
                  DropdownMenuItem(value: Freq.monthly, child: Text('month(s)')),
                  DropdownMenuItem(value: Freq.yearly, child: Text('year(s)')),
                ],
              ),
            ]),
            if (freq == Freq.weekly) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 4, children: [
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                    label: Text(_wdName(d).substring(0, 2)),
                    selected: days.contains(d),
                    onSelected: (s) => setS(() => s ? days.add(d) : days.remove(d)),
                  ),
              ]),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(
                c,
                Recurrence(freq,
                    interval: interval,
                    byDay: freq == Freq.weekly ? (days.toList()..sort()) : const [],
                    byMonthDay: freq == Freq.monthly ? (t.dueAt?.day) : null),
              ),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
  }

  static String _wdName(int d) => const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][d - 1];
}
