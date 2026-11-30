import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../domain/rules.dart';

const priorityColors = [Color(0xFF9E9E9E), Color(0xFF4A90E2), Color(0xFFF5A623), Color(0xFFE5484D)];
const priorityNames = ['None', 'Low', 'Medium', 'High'];

Color priorityColor(int p) => priorityColors[p.clamp(0, 3)];

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

String relativeDay(DateTime d, {DateTime? now}) {
  final today = dayOf(now ?? DateTime.now());
  final diff = dayOf(d).difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';
  if (diff > 1 && diff < 7) return DateFormat.EEEE().format(d);
  if (d.year == today.year) return DateFormat('d MMM').format(d);
  return DateFormat('d MMM y').format(d);
}

String hm(DateTime d) => DateFormat.jm().format(d);

String whenLabel(TaskItem t) {
  final s = t.startAt, d = t.dueAt;
  if (d == null && s == null) return '';
  if (d == null) return 'Starts ${relativeDay(s!)}${t.isAllDay ? '' : ', ${hm(s)}'}';
  if (t.isAllDay) return relativeDay(d);
  if (s != null && dayOf(s) == dayOf(d)) return '${relativeDay(d)}, ${hm(s)} – ${hm(d)}';
  return '${relativeDay(d)}, ${hm(d)}';
}

Color riskColor(Risk r, ColorScheme cs) => switch (r) {
      Risk.overdue => cs.error,
      Risk.cannotFinish => cs.error,
      Risk.atRisk => const Color(0xFFF5A623),
      Risk.none => cs.onSurfaceVariant,
    };

Future<bool> confirm(BuildContext context, String title, {String ok = 'Delete'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

void toast(BuildContext context, String msg, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), action: action));
}

Future<DateTime?> pickDateTime(BuildContext context, DateTime? initial, {bool withTime = true}) async {
  final now = DateTime.now();
  final d = await showDatePicker(
    context: context,
    initialDate: initial ?? now,
    firstDate: DateTime(now.year - 5),
    lastDate: DateTime(now.year + 20),
  );
  if (d == null || !context.mounted) return null;
  if (!withTime) return DateTime(d.year, d.month, d.day);
  final t = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(initial ?? now.add(const Duration(hours: 1))),
  );
  if (t == null) return DateTime(d.year, d.month, d.day);
  return DateTime(d.year, d.month, d.day, t.hour, t.minute);
}

Future<int?> pickMinutes(BuildContext context, String title, int? initial) async {
  final ctrl = TextEditingController(
      text: initial == null ? '' : (initial % 60 == 0 ? '${initial ~/ 60}h' : '${initial}m'));
  final r = await showDialog<int?>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'e.g. 45m, 2h, 1h 30m'),
        onSubmitted: (v) => Navigator.pop(c, parseDuration(v)),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, -1), child: const Text('Clear')),
        FilledButton(onPressed: () => Navigator.pop(c, parseDuration(ctrl.text)), child: const Text('OK')),
      ],
    ),
  );
  return r;
}

/// "1h 30m" / "90" / "2h" / "45m" -> minutes
int? parseDuration(String s) {
  final t = s.trim().toLowerCase();
  if (t.isEmpty) return null;
  final plain = int.tryParse(t);
  if (plain != null) return plain;
  var total = 0.0;
  var any = false;
  for (final m in RegExp(r'(\d+(?:\.\d+)?)\s*(h|hr|hrs|hours?|m|min|mins|minutes?|d|days?)').allMatches(t)) {
    any = true;
    final v = double.parse(m.group(1)!);
    final u = m.group(2)!;
    total += u.startsWith('h') ? v * 60 : u.startsWith('d') ? v * 1440 : v;
  }
  return any ? total.round() : null;
}

class ColorDot extends StatelessWidget {
  final Color color;
  final double size;
  const ColorDot(this.color, {super.key, this.size = 10});
  @override
  Widget build(BuildContext context) =>
      Container(width: size, height: size, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String text;
  const EmptyState(this.icon, this.text, {super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.outline)),
          ]),
        ),
      );
}
