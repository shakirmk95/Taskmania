// The pre-nativeapi window_manager API (a stable bridge in 0.7).
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/legacy.dart';

import '../data/local_store.dart';
import '../data/repository.dart';
import '../domain/models.dart';
import '../domain/widget_lists.dart';
import '../ui/quick_add.dart';
import 'ipc.dart';
import 'shell.dart';

/// Entry point of one sticky-note window (`taskmania --sticky=today`), a separate process
/// started by the tray daemon. It reads and writes the same local database and tells the
/// daemon to merge (`reload`) after a change; the daemon then syncs and re-plans reminders.
Future<void> runSticky(StickyKind kind, {int? parentPid}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final key = 'sticky.${kind.name}';
  final saved = prefs.getStringList('$key.bounds')?.map(double.tryParse).toList();
  final size = switch (kind) {
    StickyKind.quickadd => const Size(400, 250),
    StickyKind.today => const Size(340, 420),
    StickyKind.agenda => const Size(360, 520),
  };
  final pinned = prefs.getBool('$key.pinned') ?? false;

  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    WindowOptions(
      size: saved != null && saved.length == 4 && !saved.contains(null) ? Size(saved[2]!, saved[3]!) : size,
      minimumSize: const Size(260, 160),
      title: 'Taskmania · ${kind.label}',
      skipTaskbar: true,
      alwaysOnTop: pinned,
      titleBarStyle: TitleBarStyle.hidden,
    ),
    () async {
      if (saved != null && saved.length == 4 && !saved.contains(null)) {
        await windowManager.setPosition(Offset(saved[0]!, saved[1]!));
      }
      await windowManager.show();
    },
  );

  // Exit with the daemon (exit code 1 = keep it in the "reopen next time" list).
  if (parentPid != null) {
    Timer.periodic(const Duration(seconds: 5), (_) {
      if (!Directory('/proc/$parentPid').existsSync()) exit(1);
    });
  }
  runApp(_StickyApp(kind: kind, prefs: prefs));
}

class _StickyApp extends StatelessWidget {
  final StickyKind kind;
  final SharedPreferences prefs;
  const _StickyApp({required this.kind, required this.prefs});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4772FA), brightness: b),
          useMaterial3: true,
          visualDensity: VisualDensity.compact,
        );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: switch (prefs.getString('themeMode')) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      home: _StickyNote(kind: kind, prefs: prefs),
    );
  }
}

class _StickyNote extends StatefulWidget {
  final StickyKind kind;
  final SharedPreferences prefs;
  const _StickyNote({required this.kind, required this.prefs});
  @override
  State<_StickyNote> createState() => _StickyNoteState();
}

class _StickyNoteState extends State<_StickyNote> with WindowListener {
  Repository? _repo;
  LocalStore? _store;
  bool _loading = true;
  late bool _pinned = widget.prefs.getBool('$_key.pinned') ?? false;
  Timer? _watch;
  Timer? _saveBounds;
  DateTime? _dbStamp;
  int _keyNonce = 0; // rebuilds the quick-add sheet after each add

  String get _key => 'sticky.${widget.kind.name}';

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _open();
    // Repaint at least once a minute so "overdue" and time labels stay right.
    _watch = Timer.periodic(const Duration(seconds: 2), (t) => _checkDb(force: t.tick % 30 == 0));
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _watch?.cancel();
    _saveBounds?.cancel();
    _store?.close();
    super.dispose();
  }

  Future<void> _open() async {
    await widget.prefs.reload();
    final uid = widget.prefs.getString('lastUid');
    if (uid != _repo?.uid) {
      await _store?.close();
      _store = null;
      _repo = null;
      if (uid != null) {
        _store = await LocalStore.open(uid);
        _repo = Repository(_store!, uid);
        await _repo!.load();
        _dbStamp = _stamp();
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  DateTime? _stamp() {
    final path = _store?.db.path;
    if (path == null) return null;
    try {
      return File(path).lastModifiedSync();
    } catch (_) {
      return null;
    }
  }

  /// The daemon and other stickies write to the same file: reload when it changes.
  Future<void> _checkDb({bool force = false}) async {
    await widget.prefs.reload();
    if (widget.prefs.getString('lastUid') != _repo?.uid) return _open();
    final s = _stamp();
    if (_repo != null && (force || s != _dbStamp)) {
      _dbStamp = s;
      await _repo!.reloadFromStore();
      if (mounted) setState(() {});
    }
  }

  Future<void> _changed() async {
    await DesktopIpc.send('reload');
    _dbStamp = _stamp();
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------------ window

  void _rememberBounds() {
    _saveBounds?.cancel();
    _saveBounds = Timer(const Duration(milliseconds: 600), () async {
      final Rect r = await windowManager.getBounds();
      await widget.prefs.setStringList('$_key.bounds', ['${r.left}', '${r.top}', '${r.width}', '${r.height}']);
    });
  }

  @override
  void onWindowMoved() => _rememberBounds();
  @override
  void onWindowResized() => _rememberBounds();

  Future<void> _togglePin() async {
    setState(() => _pinned = !_pinned);
    await windowManager.setAlwaysOnTop(_pinned);
    await widget.prefs.setBool('$_key.pinned', _pinned);
  }

  // ------------------------------------------------------------------ UI

  Color _paper(ColorScheme cs, bool dark) => switch (widget.kind) {
        StickyKind.quickadd => dark ? const Color(0xFF4A4320) : const Color(0xFFFFF5B8),
        StickyKind.today => dark ? const Color(0xFF26324A) : const Color(0xFFE6EEFF),
        StickyKind.agenda => dark ? const Color(0xFF2B3A31) : const Color(0xFFE5F5EA),
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final repo = _repo;
    final now = DateTime.now();
    final tasks = repo == null
        ? const <TaskItem>[]
        : widget.kind == StickyKind.today
            ? WidgetLists.today(repo.tasks.values, now)
            : WidgetLists.agenda(repo.tasks.values, now);

    return Scaffold(
      backgroundColor: _paper(cs, dark),
      body: Column(children: [
        // header: drag to move
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => windowManager.startDragging(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
            child: Row(children: [
              Text(widget.kind.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              if (widget.kind != StickyKind.quickadd && repo != null) ...[
                const SizedBox(width: 6),
                Text('${tasks.length}', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
              ],
              const Spacer(),
              if (widget.kind != StickyKind.quickadd)
                _HeaderButton(Icons.add, 'Add task', () => DesktopIpc.send('link', 'taskmania://add')),
              _HeaderButton(_pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  _pinned ? 'Unpin (stop keeping on top)' : 'Keep on top', _togglePin),
              _HeaderButton(Icons.open_in_new, 'Open Taskmania', () => DesktopIpc.send('show')),
              _HeaderButton(Icons.close, 'Close note', () => exit(0)),
            ]),
          ),
        ),
        Expanded(child: _body(repo, tasks, now, cs)),
      ]),
    );
  }

  Widget _body(Repository? repo, List<TaskItem> tasks, DateTime now, ColorScheme cs) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (repo == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('Open Taskmania and sign in', textAlign: TextAlign.center),
        ),
      );
    }
    if (widget.kind == StickyKind.quickadd) {
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: QuickAddSheet(
          key: ValueKey(_keyNonce),
          repo: repo,
          onAdded: () {
            _keyNonce++;
            _changed();
          },
          onClose: () {},
        ),
      );
    }
    if (tasks.isEmpty) {
      return Center(
        child: Text(widget.kind == StickyKind.today ? 'Nothing due today' : 'No upcoming tasks',
            style: TextStyle(color: cs.onSurfaceVariant)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 8),
      itemCount: tasks.length,
      itemBuilder: (c, i) => _row(repo, tasks[i], now, cs),
    );
  }

  Widget _row(Repository repo, TaskItem t, DateTime now, ColorScheme cs) {
    final overdue = WidgetLists.isOverdue(t, now);
    final ring = switch (t.priority) {
      3 => const Color(0xFFE5484D),
      2 => const Color(0xFFF5A524),
      1 => const Color(0xFF4772FA),
      _ => cs.outline,
    };
    final listColor = t.listId == null ? null : repo.lists[t.listId]?.color;
    final line =
        widget.kind == StickyKind.today ? WidgetLists.todayLine(t, now) : WidgetLists.agendaLine(t, now);
    return InkWell(
      onTap: () => DesktopIpc.send('link', 'taskmania://task?id=${t.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
        child: Row(children: [
          IconButton(
            tooltip: 'Complete',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.radio_button_unchecked, color: ring),
            onPressed: () async {
              await repo.completeTask(t);
              await _changed();
            },
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(line,
                  style: TextStyle(fontSize: 12, color: overdue ? cs.error : cs.onSurfaceVariant)),
            ]),
          ),
          if (listColor != null)
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(left: 6),
              decoration: BoxDecoration(color: Color(listColor), shape: BoxShape.circle),
            ),
        ]),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _HeaderButton(this.icon, this.tooltip, this.onTap);
  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(icon, size: 18),
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
      );
}
