import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../domain/models.dart';
import 'common.dart';
import 'lists_dialogs.dart' show listColors;

/// Countdowns to important dates (exams, trips, birthdays with yearly repeat).
class CountdownPage extends StatefulWidget {
  const CountdownPage({super.key});
  @override
  State<CountdownPage> createState() => _CountdownPageState();
}

class _CountdownPageState extends State<CountdownPage> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repoOf(context);
    final now = DateTime.now();
    final items = repo.countdowns.values.toList()..sort((a, b) => a.nextTarget.compareTo(b.nextTarget));
    final upcoming = items.where((c) => !c.nextTarget.isBefore(dayOf(now))).toList();
    final past = items.where((c) => c.nextTarget.isBefore(dayOf(now))).toList();

    return Scaffold(
      body: items.isEmpty
          ? const EmptyState(Icons.hourglass_empty, 'Count down to exams, trips, launches or birthdays.\nTap + to add one.')
          : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
              for (final c in upcoming) _CountdownCard(c, now),
              if (past.isNotEmpty) ...[
                const Padding(padding: EdgeInsets.fromLTRB(4, 16, 4, 4), child: Text('Passed')),
                for (final c in past) _CountdownCard(c, now),
              ],
            ]),
      floatingActionButton: FloatingActionButton(
        heroTag: 'countdown-add',
        onPressed: () => editCountdown(context, null),
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _CountdownCard extends StatelessWidget {
  final Countdown c;
  final DateTime now;
  const _CountdownCard(this.c, this.now);

  @override
  Widget build(BuildContext context) {
    final target = c.nextTarget;
    final days = dayOf(target).difference(dayOf(now)).inDays;
    final diff = target.difference(now);
    final color = Color(c.color);
    final String big;
    final String unit;
    if (days.abs() >= 1) {
      big = '${days.abs()}';
      unit = days.abs() == 1 ? 'day' : 'days';
    } else if (diff.isNegative) {
      big = 'Today';
      unit = '';
    } else {
      big = '${diff.inHours}h ${diff.inMinutes % 60}m';
      unit = 'left';
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => editCountdown(context, c),
        child: Row(children: [
          Container(width: 6, height: 84, color: color),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  '${DateFormat('EEE, d MMM y').format(target)}${c.repeatYearly ? ' · every year' : ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(big, style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: color, fontWeight: FontWeight.bold)),
              if (unit.isNotEmpty) Text(days < 0 ? '$unit ago' : unit, style: Theme.of(context).textTheme.labelSmall),
            ]),
          ),
        ]),
      ),
    );
  }
}

Future<void> editCountdown(BuildContext context, Countdown? existing) async {
  final repo = AppScope.repoOf(context);
  final title = TextEditingController(text: existing?.title ?? '');
  var date = existing?.targetAt ?? dayOf(DateTime.now()).add(const Duration(days: 30));
  var yearly = existing?.repeatYearly ?? false;
  var color = existing?.color ?? listColors[repo.countdowns.length % listColors.length];

  final action = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(existing == null ? 'New countdown' : 'Edit countdown'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: title,
            autofocus: existing == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Title'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: Text(DateFormat('EEE, d MMM y').format(date)),
            onTap: () async {
              final d = await pickDateTime(c, date, withTime: false);
              if (d != null) setS(() => date = d);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Repeat every year'),
            value: yearly,
            onChanged: (v) => setS(() => yearly = v),
          ),
          Wrap(spacing: 8, children: [
            for (final col in listColors.take(8))
              GestureDetector(
                onTap: () => setS(() => color = col),
                child: CircleAvatar(
                  radius: 13,
                  backgroundColor: Color(col),
                  child: color == col ? const Icon(Icons.check, size: 14, color: Colors.white) : null,
                ),
              ),
          ]),
        ]),
        actions: [
          if (existing != null) TextButton(onPressed: () => Navigator.pop(c, 'delete'), child: const Text('Delete')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, 'save'), child: const Text('Save')),
        ],
      ),
    ),
  );
  if (action == 'save' && title.text.trim().isNotEmpty) {
    final cd = existing ?? Countdown(title: title.text.trim(), targetAt: date);
    cd
      ..title = title.text.trim()
      ..targetAt = date
      ..repeatYearly = yearly
      ..color = color;
    await repo.saveCountdown(cd);
  } else if (action == 'delete' && existing != null) {
    await repo.deleteCountdown(existing);
  }
}
