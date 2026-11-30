import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../domain/models.dart';
import '../domain/rules.dart';
import '../domain/smart_parser.dart';
import 'local_store.dart';

/// In-memory view of the user's data backed by [LocalStore]. All UI reads go through here.
class Repository extends ChangeNotifier {
  final LocalStore store;
  final String uid;

  final Map<String, TaskItem> tasks = {};
  final Map<String, TaskList> lists = {};
  final Map<String, Countdown> countdowns = {};
  final Map<String, Note> notes = {};
  CategoryGuesser guesser = CategoryGuesser();

  /// Called after every local modification (sync push).
  VoidCallback? onLocalChange;

  /// Called whenever tasks changed locally or remotely (notification reschedule, widgets).
  VoidCallback? onTasksChanged;

  Repository(this.store, this.uid);

  Future<void> load() async {
    for (final j in await store.all(Collections.tasks)) {
      final t = TaskItem.fromJson(j);
      tasks[t.id] = t;
    }
    for (final j in await store.all(Collections.lists)) {
      final l = TaskList.fromJson(j);
      lists[l.id] = l;
    }
    for (final j in await store.all(Collections.countdowns)) {
      final c = Countdown.fromJson(j);
      countdowns[c.id] = c;
    }
    for (final j in await store.all(Collections.notes)) {
      final n = Note.fromJson(j);
      notes[n.id] = n;
    }
    final g = await store.meta('guesser');
    if (g != null) {
      final raw = jsonDecode(g) as Map<String, dynamic>;
      guesser = CategoryGuesser(raw.map((k, v) =>
          MapEntry(k, (v as Map).map((a, b) => MapEntry(a as String, (b as num).toInt())))));
    }
    await _seedDefaults();
    notifyListeners();
  }

  /// Re-reads records written by other isolates (widget actions, quick-add window, background
  /// worker, notification buttons) and merges anything newer than what is in memory.
  Future<void> reloadFromStore() async {
    var changed = false;
    var tasksChanged = false;
    Future<void> merge<T extends Entity>(
        String c, Map<String, T> map, T Function(Map<String, dynamic>) parse) async {
      final rows = await store.all(c);
      final seen = <String>{};
      for (final j in rows) {
        final e = parse(j);
        seen.add(e.id);
        final cur = map[e.id];
        if (cur == null || e.updatedAt > cur.updatedAt) {
          map[e.id] = e;
          changed = true;
          if (c == Collections.tasks) tasksChanged = true;
        }
      }
      // deleted elsewhere
      for (final id in map.keys.where((k) => !seen.contains(k)).toList()) {
        map.remove(id);
        changed = true;
        if (c == Collections.tasks) tasksChanged = true;
      }
    }

    await merge(Collections.tasks, tasks, TaskItem.fromJson);
    await merge(Collections.lists, lists, TaskList.fromJson);
    await merge(Collections.countdowns, countdowns, Countdown.fromJson);
    await merge(Collections.notes, notes, Note.fromJson);
    if (changed) {
      notifyListeners();
      onLocalChange?.call(); // push anything other isolates marked dirty
      if (tasksChanged) onTasksChanged?.call();
    }
  }

  /// Default lists use fixed ids so two devices seeding offline converge to the same records.
  Future<void> _seedDefaults() async {
    if (await store.meta('seeded') != null) return;
    final defaults = [
      TaskList(id: 'default-work', name: 'Work', color: 0xFF3F7DE8, sortOrder: 1, keywords: [
        'meeting', 'client', 'report', 'deploy', 'review', 'email', 'presentation', 'office',
        'standup', 'invoice', 'project', 'deadline',
      ]),
      TaskList(id: 'default-personal', name: 'Personal', color: 0xFF2BB673, sortOrder: 2, keywords: [
        'mom', 'dad', 'birthday', 'gym', 'doctor', 'dentist', 'call', 'family', 'friend', 'workout',
      ]),
      TaskList(id: 'default-shopping', name: 'Shopping', color: 0xFFF2994A, sortOrder: 3, keywords: [
        'buy', 'groceries', 'grocery', 'order', 'milk', 'shop', 'amazon', 'vegetables',
      ]),
      TaskList(id: 'default-finance', name: 'Finance', color: 0xFF9B51E0, sortOrder: 4, keywords: [
        'pay', 'bill', 'rent', 'tax', 'emi', 'bank', 'insurance', 'loan', 'salary', 'electricity',
      ]),
    ];
    for (final l in defaults) {
      if (!lists.containsKey(l.id)) {
        l.updatedAt = 1; // oldest possible: any user edit on another device wins
        lists[l.id] = l;
        await store.put(Collections.lists, l.toJson());
      }
    }
    await store.setMeta('seeded', '1');
    onLocalChange?.call();
  }

  // ---------------------------------------------------------------- generic save

  Future<void> _save(String collection, Entity e) async {
    final n = nowMs();
    e.updatedAt = n > e.updatedAt ? n : e.updatedAt + 1;
    await store.put(collection, e.toJson());
    notifyListeners();
    onLocalChange?.call();
    if (collection == Collections.tasks) onTasksChanged?.call();
  }

  /// Applies a record pulled from Firestore if it is newer than ours (last-write-wins).
  Future<bool> applyRemote(String collection, Map<String, dynamic> json) async {
    final id = json['id'] as String?;
    if (id == null) return false;
    final remoteTs = (json['updatedAt'] as num?)?.toInt() ?? 0;
    final localTs = await store.updatedAtOf(collection, id);
    if (localTs != null && localTs >= remoteTs) return false;
    await store.put(collection, json, dirty: false);
    final deleted = json['deleted'] == true;
    switch (collection) {
      case Collections.tasks:
        deleted ? tasks.remove(id) : tasks[id] = TaskItem.fromJson(json);
      case Collections.lists:
        deleted ? lists.remove(id) : lists[id] = TaskList.fromJson(json);
      case Collections.countdowns:
        deleted ? countdowns.remove(id) : countdowns[id] = Countdown.fromJson(json);
      case Collections.notes:
        deleted ? notes.remove(id) : notes[id] = Note.fromJson(json);
    }
    _scheduleNotify(collection == Collections.tasks);
    return true;
  }

  Timer? _notifyTimer;
  bool _tasksTouched = false;
  void _scheduleNotify(bool tasksChanged) {
    _tasksTouched |= tasksChanged;
    _notifyTimer?.cancel();
    _notifyTimer = Timer(const Duration(milliseconds: 150), () {
      notifyListeners();
      if (_tasksTouched) onTasksChanged?.call();
      _tasksTouched = false;
    });
  }

  // ---------------------------------------------------------------- tasks

  TaskItem? task(String id) => tasks[id];

  Future<void> saveTask(TaskItem t, {bool learn = false}) async {
    tasks[t.id] = t;
    if (learn && t.listId != null) {
      guesser.learn(t.title, t.listId);
      await store.setMeta('guesser', jsonEncode(guesser.learned));
    }
    await _save(Collections.tasks, t);
  }

  Future<void> deleteTask(TaskItem t) async {
    t.deleted = true;
    tasks.remove(t.id);
    await _save(Collections.tasks, t);
  }

  /// Marks done. Repeating tasks roll forward and a completed snapshot is kept in history.
  /// Returns the history snapshot created for a repeating task (null otherwise).
  Future<TaskItem?> completeTask(TaskItem t) async {
    if (t.timerStartedAt != null) _stopTimerInPlace(t);
    final snapshot = DeadlineRules.advanceRecurring(t);
    if (snapshot != null) {
      tasks[snapshot.id] = snapshot;
      await _save(Collections.tasks, snapshot);
      await saveTask(t);
    } else {
      t.status = TaskStatus.done;
      t.completedAt = DateTime.now();
      await saveTask(t);
    }
    return snapshot;
  }

  Future<void> reopenTask(TaskItem t) async {
    t.status = TaskStatus.open;
    t.completedAt = null;
    await saveTask(t);
  }

  Future<void> startTimer(TaskItem t) async {
    for (final other in tasks.values.where((x) => x.timerStartedAt != null && x.id != t.id)) {
      _stopTimerInPlace(other);
      await saveTask(other);
    }
    t.timerStartedAt = DateTime.now();
    await saveTask(t);
  }

  Future<void> stopTimer(TaskItem t) async {
    _stopTimerInPlace(t);
    await saveTask(t);
  }

  void _stopTimerInPlace(TaskItem t) {
    final s = t.timerStartedAt;
    if (s == null) return;
    t.consumedMinutes += DateTime.now().difference(s).inMinutes;
    t.timerStartedAt = null;
  }

  /// Creates a task from a smart-parsed line.
  Future<TaskItem> addParsed(ParsedTask p, {String? fallbackListId, List<String> extraTags = const []}) async {
    String? listId;
    if (p.listName != null) {
      final name = p.listName!.toLowerCase();
      listId = lists.values.where((l) => l.name.toLowerCase() == name).firstOrNull?.id;
      if (listId == null) {
        final l = TaskList(name: p.listName!, color: _palette[lists.length % _palette.length]);
        await saveList(l);
        listId = l.id;
      }
    }
    listId ??= fallbackListId ?? guesser.guess(p.title, sortedLists);
    final t = TaskItem(
      title: p.title,
      listId: listId,
      tags: {...p.tags, ...extraTags}.toList(),
      priority: p.priority ?? 0,
      startAt: p.startAt,
      dueAt: p.dueAt,
      isAllDay: p.isAllDay,
      effortMinutes: p.effortMinutes,
      rrule: p.rrule,
      reminders: p.reminders,
    );
    await saveTask(t, learn: p.listName != null);
    return t;
  }

  // ---------------------------------------------------------------- lists

  List<TaskList> get sortedLists =>
      lists.values.toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  Future<void> saveList(TaskList l) async {
    lists[l.id] = l;
    await _save(Collections.lists, l);
  }

  Future<void> deleteList(TaskList l) async {
    for (final t in tasks.values.where((t) => t.listId == l.id).toList()) {
      t.listId = null; // move to Inbox
      await saveTask(t);
    }
    l.deleted = true;
    lists.remove(l.id);
    await _save(Collections.lists, l);
  }

  List<String> get allTags {
    final s = <String>{};
    for (final t in tasks.values) {
      s.addAll(t.tags);
    }
    return s.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  // ---------------------------------------------------------------- countdowns & notes

  Future<void> saveCountdown(Countdown c) async {
    countdowns[c.id] = c;
    await _save(Collections.countdowns, c);
  }

  Future<void> deleteCountdown(Countdown c) async {
    c.deleted = true;
    countdowns.remove(c.id);
    await _save(Collections.countdowns, c);
  }

  Future<void> saveNote(Note n) async {
    notes[n.id] = n;
    await _save(Collections.notes, n);
  }

  Future<void> deleteNote(Note n) async {
    n.deleted = true;
    notes.remove(n.id);
    await _save(Collections.notes, n);
  }

  @override
  void dispose() {
    _notifyTimer?.cancel();
    super.dispose();
  }
}

const _palette = [
  0xFF3F7DE8, 0xFF2BB673, 0xFFF2994A, 0xFF9B51E0, 0xFFEB5757, 0xFF00A3BF, 0xFFB7950B, 0xFF6D4C41,
];
