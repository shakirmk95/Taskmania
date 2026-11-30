import 'dart:async';
import 'dart:io';

import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/repository.dart';
import '../data/sync_engine.dart';
import '../domain/models.dart';
import '../services/battery.dart';
import '../services/calendar_sync.dart';
import '../services/notifications.dart';
import '../services/widget_sync.dart';
import 'calendar_widgets.dart';
import 'common.dart';
import 'countdown_page.dart';
import 'lists_dialogs.dart';
import 'matrix_page.dart';
import 'month_view.dart';
import 'notes_page.dart';
import 'quick_add.dart';
import 'settings_page.dart';
import 'task_editor.dart';
import 'task_tile.dart';
import 'timeline_page.dart';

enum FilterKind { today, next7, calendar, inbox, all, completed, list, tag }

class TaskFilter {
  final FilterKind kind;
  final String? arg;
  const TaskFilter(this.kind, [this.arg]);
  @override
  bool operator ==(Object other) => other is TaskFilter && other.kind == kind && other.arg == arg;
  @override
  int get hashCode => Object.hash(kind, arg);
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  TaskFilter _filter = const TaskFilter(FilterKind.today);

  StreamSubscription<Uri?>? _widgetClicks;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    NotificationService.instance.openTask.addListener(_openFromNotification);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openFromNotification();
      if (Platform.isAndroid) {
        HomeWidget.initiallyLaunchedFromHomeWidget().then(_onWidgetUri);
        BatteryOptimization.promptOnce(context, AppScope.of(context).settings);
      }
    });
    // Android home-screen widgets, or the desktop tray/sticky windows (same taskmania:// links).
    _widgetClicks = Platform.isAndroid ? HomeWidget.widgetClicked.listen(_onWidgetUri) : WidgetSync.desktopLinks.stream.listen(_onWidgetUri);
    // Widgets, the quick-add window, notification buttons and the background worker write to
    // the same database from other isolates: merge their changes when we come back.
    // Also pick up edits made to exported events in a calendar app.
    _lifecycle = AppLifecycleListener(onResume: () async {
      final scope = AppScope.of(context);
      await scope.session.repo.reloadFromStore();
      CalendarSync.schedule(scope.session.repo, scope.settings);
    });
  }

  @override
  void dispose() {
    NotificationService.instance.openTask.removeListener(_openFromNotification);
    _widgetClicks?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  /// taskmania://task?id=… opens a task; taskmania://add opens quick add.
  Future<void> _onWidgetUri(Uri? uri) async {
    if (uri == null || !mounted) return;
    final repo = AppScope.repoOf(context);
    await repo.reloadFromStore();
    if (!mounted) return;
    switch (uri.host) {
      case 'task':
        final t = repo.task(uri.queryParameters['id'] ?? '');
        if (t != null) openTaskEditor(context, t);
      case 'add':
        showQuickAdd(context, startVoice: uri.queryParameters['voice'] == '1');
      case 'today':
        setState(() {
          _tab = 0;
          _filter = const TaskFilter(FilterKind.today);
        });
      case 'agenda':
        setState(() {
          _tab = 0;
          _filter = const TaskFilter(FilterKind.next7);
        });
    }
  }

  void _openFromNotification() {
    final id = NotificationService.instance.openTask.value;
    if (id == null || !mounted) return;
    NotificationService.instance.openTask.value = null;
    final t = AppScope.repoOf(context).task(id);
    if (t != null) openTaskEditor(context, t);
  }

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repoOf(context);
    return ListenableBuilder(
      listenable: repo,
      builder: (context, _) {
        final pages = [
          TasksView(filter: _filter),
          const MatrixPage(),
          const TimelinePage(),
          const CountdownPage(),
          const NotesPage(),
        ];
        return Scaffold(
          appBar: AppBar(
            title: Text(_title(repo)),
            actions: [
              const _SyncIndicator(),
              IconButton(
                tooltip: 'Search',
                icon: const Icon(Icons.search),
                onPressed: () => showSearch(context: context, delegate: _TaskSearch(repo)),
              ),
            ],
          ),
          drawer: _buildDrawer(repo),
          body: pages[_tab],
          floatingActionButton: _tab <= 2
              ? GestureDetector(
                  onLongPress: () => showQuickAdd(context, startVoice: true),
                  child: FloatingActionButton(
                    tooltip: 'Add task (long-press for voice)',
                    onPressed: () => showQuickAdd(
                      context,
                      listId: _filter.kind == FilterKind.list ? _filter.arg : null,
                      tag: _filter.kind == FilterKind.tag ? _filter.arg : null,
                      defaultDue: _tab == 0 && _filter.kind == FilterKind.today ? dayOf(DateTime.now()) : null,
                    ),
                    child: const Icon(Icons.add),
                  ),
                )
              : null,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.check_circle_outline), selectedIcon: Icon(Icons.check_circle), label: 'Tasks'),
              NavigationDestination(icon: Icon(Icons.grid_view), label: 'Matrix'),
              NavigationDestination(icon: Icon(Icons.view_timeline_outlined), selectedIcon: Icon(Icons.view_timeline), label: 'Timeline'),
              NavigationDestination(icon: Icon(Icons.hourglass_empty), selectedIcon: Icon(Icons.hourglass_full), label: 'Countdown'),
              NavigationDestination(icon: Icon(Icons.sticky_note_2_outlined), selectedIcon: Icon(Icons.sticky_note_2), label: 'Notes'),
            ],
          ),
        );
      },
    );
  }

  String _title(Repository repo) {
    if (_tab != 0) return const ['Tasks', 'Eisenhower Matrix', 'Timeline', 'Countdown', 'Notes'][_tab];
    return switch (_filter.kind) {
      FilterKind.today => 'Today',
      FilterKind.next7 => 'Next 7 Days',
      FilterKind.inbox => 'Inbox',
      FilterKind.all => 'All tasks',
      FilterKind.completed => 'Completed',
      FilterKind.calendar => 'Calendar',
      FilterKind.list => repo.lists[_filter.arg]?.name ?? 'List',
      FilterKind.tag => '#${_filter.arg}',
    };
  }

  Widget _buildDrawer(Repository repo) {
    final user = AppScope.of(context).session.user;
    int count(bool Function(TaskItem) f) => repo.tasks.values.where((t) => t.isOpen && f(t)).length;
    final endToday = dayOf(DateTime.now()).add(const Duration(days: 1));
    final end7 = dayOf(DateTime.now()).add(const Duration(days: 8));

    Widget item(TaskFilter f, IconData icon, String label, {int? n, Color? color, Widget? leading}) => ListTile(
          leading: leading ?? Icon(icon, color: color),
          title: Text(label),
          trailing: n == null || n == 0 ? null : Text('$n'),
          selected: _tab == 0 && _filter == f,
          onTap: () {
            setState(() {
              _filter = f;
              _tab = 0;
            });
            Navigator.pop(context);
          },
        );

    return NavigationDrawer(
      children: [
        UserAccountsDrawerHeader(
          accountName: Text(user.displayName ?? 'Taskmania'),
          accountEmail: Text(user.email ?? ''),
          currentAccountPicture: CircleAvatar(
            child: Text((user.displayName ?? user.email ?? '?').characters.first.toUpperCase()),
          ),
        ),
        item(const TaskFilter(FilterKind.today), Icons.today, 'Today',
            n: count((t) => t.dueAt != null && t.dueAt!.isBefore(endToday))),
        item(const TaskFilter(FilterKind.next7), Icons.date_range, 'Next 7 Days',
            n: count((t) => t.dueAt != null && t.dueAt!.isBefore(end7))),
        item(const TaskFilter(FilterKind.calendar), Icons.calendar_month, 'Calendar'),
        item(const TaskFilter(FilterKind.inbox), Icons.inbox, 'Inbox', n: count((t) => t.listId == null)),
        item(const TaskFilter(FilterKind.all), Icons.all_inbox, 'All', n: count((_) => true)),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(children: [
            Text('Lists', style: Theme.of(context).textTheme.labelLarge),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'New list',
              onPressed: () => editListDialog(context, repo, null),
            ),
          ]),
        ),
        for (final l in repo.sortedLists)
          GestureDetector(
            onLongPress: () => editListDialog(context, repo, l),
            child: item(TaskFilter(FilterKind.list, l.id), Icons.circle, l.name,
                leading: ColorDot(Color(l.color), size: 14), n: count((t) => t.listId == l.id)),
          ),
        if (repo.allTags.isNotEmpty) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text('Tags', style: Theme.of(context).textTheme.labelLarge),
          ),
          for (final tag in repo.allTags)
            item(TaskFilter(FilterKind.tag, tag), Icons.tag, tag, n: count((t) => t.tags.contains(tag))),
        ],
        const Divider(),
        item(const TaskFilter(FilterKind.completed), Icons.done_all, 'Completed'),
        ListTile(
          leading: const Icon(Icons.settings_outlined),
          title: const Text('Settings'),
          onTap: () {
            Navigator.pop(context);
            Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsPage()));
          },
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------- tasks view

int compareTasks(TaskItem a, TaskItem b) {
  final ad = a.dueAt, bd = b.dueAt;
  if (ad != null && bd != null) {
    // all-day tasks first within the same day
    final c = dayOf(ad).compareTo(dayOf(bd));
    if (c != 0) return c;
    if (a.isAllDay != b.isAllDay) return a.isAllDay ? -1 : 1;
    final ct = ad.compareTo(bd);
    if (ct != 0) return ct;
  } else if (ad != null) {
    return -1;
  } else if (bd != null) {
    return 1;
  }
  final p = b.priority.compareTo(a.priority);
  if (p != 0) return p;
  return a.sortOrder.compareTo(b.sortOrder);
}

class TasksView extends StatelessWidget {
  final TaskFilter filter;
  const TasksView({super.key, required this.filter});

  @override
  Widget build(BuildContext context) {
    if (filter.kind == FilterKind.calendar) return const MonthView();
    final repo = AppScope.repoOf(context);
    final now = DateTime.now();
    final today = dayOf(now);
    final tomorrow = today.add(const Duration(days: 1));
    final in8 = today.add(const Duration(days: 8));
    final all = repo.tasks.values;

    final groups = <String, List<TaskItem>>{};
    void add(String g, TaskItem t) => groups.putIfAbsent(g, () => []).add(t);

    String bucket(TaskItem t) {
      final d = t.dueAt;
      if (d == null) return 'No date';
      final end = t.isAllDay ? d.add(const Duration(days: 1)) : d;
      if (end.isBefore(now) && dayOf(d).isBefore(today)) return 'Overdue';
      if (dayOf(d) == today) return 'Today';
      if (dayOf(d) == tomorrow) return 'Tomorrow';
      if (d.isBefore(in8)) return 'Next 7 days';
      return 'Later';
    }

    switch (filter.kind) {
      case FilterKind.today:
        for (final t in all.where((t) => t.isOpen)) {
          final b = bucket(t);
          final startsToday = t.startAt != null && dayOf(t.startAt!) == today;
          if (b == 'Overdue' || b == 'Today') {
            add(b, t);
          } else if (startsToday) {
            add('Today', t);
          }
        }
        for (final t in all.where((t) => t.isDone && t.completedAt != null && dayOf(t.completedAt!) == today)) {
          add('Completed today', t);
        }
      case FilterKind.next7:
        for (final t in all.where((t) => t.isOpen && t.dueAt != null && t.dueAt!.isBefore(in8))) {
          final b = bucket(t);
          add(b == 'Overdue' ? b : relativeDay(t.dueAt!), t);
        }
      case FilterKind.calendar:
        break; // handled above
      case FilterKind.completed:
        final done = all.where((t) => !t.isOpen).toList()
          ..sort((a, b) => (b.completedAt ?? DateTime(0)).compareTo(a.completedAt ?? DateTime(0)));
        for (final t in done.take(300)) {
          add(t.completedAt == null ? 'Earlier' : relativeDay(t.completedAt!), t);
        }
      case FilterKind.inbox:
      case FilterKind.all:
      case FilterKind.list:
      case FilterKind.tag:
        bool match(TaskItem t) => switch (filter.kind) {
              FilterKind.inbox => t.listId == null,
              FilterKind.list => t.listId == filter.arg,
              FilterKind.tag => t.tags.contains(filter.arg),
              _ => true,
            };
        for (final t in all.where((t) => t.isOpen && match(t))) {
          add(bucket(t), t);
        }
    }

    if (filter.kind == FilterKind.today) {
      // Today also lists events from the phone calendars chosen in Settings.
      return CalendarEventsBuilder(
        from: today,
        to: tomorrow,
        builder: (context, events) => _build(groups, events),
      );
    }
    return _build(groups, const []);
  }

  Widget _build(Map<String, List<TaskItem>> groups, List<CalendarEvent> events) {
    if (groups.isEmpty && events.isEmpty) {
      return EmptyState(
        filter.kind == FilterKind.today ? Icons.wb_sunny_outlined : Icons.check_circle_outline,
        filter.kind == FilterKind.today ? 'Nothing due today.\nEnjoy your day or add a task with +' : 'No tasks here',
      );
    }

    const order = ['Overdue', 'Today', 'Tomorrow', 'Next 7 days', 'Later', 'No date', 'Completed today'];
    final keys = groups.keys.toList();
    if (filter.kind != FilterKind.completed && filter.kind != FilterKind.next7) {
      keys.sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
    } else if (filter.kind == FilterKind.next7) {
      keys.sort((a, b) {
        if (a == 'Overdue') return -1;
        if (b == 'Overdue') return 1;
        return groups[a]!.first.dueAt!.compareTo(groups[b]!.first.dueAt!);
      });
    }

    final showList = filter.kind != FilterKind.list;
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        for (final k in keys) ...[
          if (k != 'Overdue' && events.isNotEmpty && k == keys.firstWhere((x) => x != 'Overdue')) ..._events(events),
          _GroupHeader(k, groups[k]!.length, danger: k == 'Overdue'),
          for (final t in (groups[k]!..sort(compareTasks))) TaskTile(t, showList: showList),
        ],
        if (events.isNotEmpty && keys.every((k) => k == 'Overdue')) ..._events(events),
      ],
    );
  }

  List<Widget> _events(List<CalendarEvent> events) => [
        _GroupHeader('Calendar', events.length),
        for (final e in events) CalendarEventTile(e),
      ];
}

class _GroupHeader extends StatelessWidget {
  final String title;
  final int n;
  final bool danger;
  const _GroupHeader(this.title, this.n, {this.danger = false});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Row(children: [
        Text(title,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(color: danger ? cs.error : cs.primary, fontWeight: FontWeight.w600)),
        const SizedBox(width: 6),
        Text('$n', style: TextStyle(color: cs.outline)),
      ]),
    );
  }
}

class _SyncIndicator extends StatelessWidget {
  const _SyncIndicator();
  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).session.sync;
    return ValueListenableBuilder<SyncState>(
      valueListenable: sync.state,
      builder: (context, s, _) {
        final (icon, tip) = switch (s) {
          SyncState.idle => (Icons.cloud_done_outlined, 'Synced'),
          SyncState.syncing => (Icons.cloud_sync_outlined, 'Syncing…'),
          SyncState.offline => (Icons.cloud_off_outlined, 'Offline – changes saved on this device'),
          SyncState.error => (Icons.error_outline, 'Sync error: ${sync.lastError.value ?? ''}'),
        };
        return IconButton(
          tooltip: tip,
          icon: Icon(icon, size: 20),
          onPressed: () {
            toast(context, tip);
            sync.schedulePush(immediate: true);
          },
        );
      },
    );
  }
}

class _TaskSearch extends SearchDelegate<void> {
  final Repository repo;
  _TaskSearch(this.repo);

  @override
  List<Widget>? buildActions(BuildContext context) =>
      [if (query.isNotEmpty) IconButton(icon: const Icon(Icons.clear), onPressed: () => query = '')];

  @override
  Widget? buildLeading(BuildContext context) =>
      IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => close(context, null));

  @override
  Widget buildResults(BuildContext context) => buildSuggestions(context);

  @override
  Widget buildSuggestions(BuildContext context) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const SizedBox();
    final hits = repo.tasks.values
        .where((t) =>
            t.title.toLowerCase().contains(q) ||
            t.descriptionMd.toLowerCase().contains(q) ||
            t.tags.any((g) => g.toLowerCase().contains(q)))
        .toList()
      ..sort((a, b) => a.isOpen == b.isOpen ? compareTasks(a, b) : (a.isOpen ? -1 : 1));
    // search results need the app scope of the page that opened search
    return ListView(children: [
      for (final t in hits.take(100))
        ListTile(
          leading: Icon(t.isOpen ? Icons.radio_button_unchecked : Icons.check_circle, color: priorityColor(t.priority)),
          title: Text(t.title),
          subtitle: Text(whenLabel(t)),
          onTap: () {
            close(context, null);
            openTaskEditor(context, t);
          },
        ),
    ]);
  }
}
