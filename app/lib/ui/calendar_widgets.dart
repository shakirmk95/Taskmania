import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../services/calendar_sync.dart';

/// Loads phone-calendar events for [from]..[to] and rebuilds when settings,
/// exported events or the app's foreground state change.
class CalendarEventsBuilder extends StatefulWidget {
  final DateTime from;
  final DateTime to;
  final Widget Function(BuildContext context, List<CalendarEvent> events) builder;
  const CalendarEventsBuilder({super.key, required this.from, required this.to, required this.builder});

  @override
  State<CalendarEventsBuilder> createState() => _CalendarEventsBuilderState();
}

class _CalendarEventsBuilderState extends State<CalendarEventsBuilder> {
  List<CalendarEvent> _events = const [];
  AppScope? _scope;
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: _load);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    if (!identical(s, _scope)) {
      _scope?.settings.removeListener(_load);
      _scope = s;
      s.settings.addListener(_load);
      _load();
    }
  }

  @override
  void initState() {
    super.initState();
    CalendarSync.changes.addListener(_load);
    _life; // start listening
  }

  @override
  void didUpdateWidget(CalendarEventsBuilder old) {
    super.didUpdateWidget(old);
    if (old.from != widget.from || old.to != widget.to) _load();
  }

  @override
  void dispose() {
    CalendarSync.changes.removeListener(_load);
    _scope?.settings.removeListener(_load);
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final scope = _scope;
    if (scope == null || !CalendarSync.supported) return;
    final ev = await CalendarSync.events(scope.settings, scope.session.repo, widget.from, widget.to);
    if (mounted) setState(() => _events = ev);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _events);
}

String eventTimeLabel(CalendarEvent e) {
  if (e.allDay) return 'All day';
  final f = DateFormat.jm();
  return '${f.format(e.begin)} – ${f.format(e.end)}';
}

class CalendarEventTile extends StatelessWidget {
  final CalendarEvent event;
  const CalendarEventTile(this.event, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final past = !event.allDay && event.end.isBefore(DateTime.now());
    return ListTile(
      dense: true,
      leading: Container(
        width: 4,
        height: 32,
        decoration: BoxDecoration(color: Color(event.color), borderRadius: BorderRadius.circular(2)),
      ),
      minLeadingWidth: 4,
      title: Text(event.title,
          style: TextStyle(
              color: past ? cs.outline : null, decoration: past ? TextDecoration.lineThrough : null)),
      subtitle: Text([
        eventTimeLabel(event),
        if (event.location != null && event.location!.isNotEmpty) event.location!,
        event.calendar,
      ].join(' · ')),
      trailing: Icon(Icons.event_outlined, size: 18, color: cs.outline),
      onTap: () => CalendarSync.open(event),
    );
  }
}
