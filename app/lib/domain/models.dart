import 'package:uuid/uuid.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();
int nowMs() => DateTime.now().millisecondsSinceEpoch;

DateTime? _dt(Object? v) =>
    v == null ? null : DateTime.fromMillisecondsSinceEpoch((v as num).toInt());
int? _ms(DateTime? d) => d?.millisecondsSinceEpoch;

/// Collections that are synced 1:1 with Firestore `users/{uid}/{collection}`.
class Collections {
  static const tasks = 'tasks';
  static const lists = 'lists';
  static const countdowns = 'countdowns';
  static const notes = 'notes';
  static const all = [tasks, lists, countdowns, notes];
}

/// Common fields for every synced record.
abstract class Entity {
  String get id;
  int updatedAt = 0;
  bool deleted = false;
  Map<String, dynamic> toJson();
}

enum TaskStatus { open, done, wontDo }

enum ReminderAnchor { start, due }

class Reminder {
  final ReminderAnchor anchor;

  /// Minutes relative to the anchor; negative = before.
  final int offsetMin;

  const Reminder(this.anchor, this.offsetMin);

  Map<String, dynamic> toJson() => {'anchor': anchor.name, 'offsetMin': offsetMin};
  factory Reminder.fromJson(Map<String, dynamic> j) => Reminder(
        ReminderAnchor.values.asNameMap()[j['anchor']] ?? ReminderAnchor.due,
        (j['offsetMin'] as num?)?.toInt() ?? 0,
      );

  String describe() {
    final what = anchor == ReminderAnchor.start ? 'start' : 'due';
    if (offsetMin == 0) return 'At $what time';
    final m = offsetMin.abs();
    final txt = m % 1440 == 0
        ? '${m ~/ 1440} d'
        : m % 60 == 0
            ? '${m ~/ 60} h'
            : '$m min';
    return '$txt ${offsetMin < 0 ? 'before' : 'after'} $what';
  }

  @override
  bool operator ==(Object other) =>
      other is Reminder && other.anchor == anchor && other.offsetMin == offsetMin;
  @override
  int get hashCode => Object.hash(anchor, offsetMin);
}

/// A checklist item inside a task (stored in the task document).
class Subtask {
  final String id;
  String title;
  bool done;

  Subtask({String? id, required this.title, this.done = false}) : id = id ?? newId();

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'done': done};
  factory Subtask.fromJson(Map<String, dynamic> j) => Subtask(
        id: j['id'] as String?,
        title: (j['title'] as String?) ?? '',
        done: (j['done'] as bool?) ?? false,
      );
}

class TaskItem extends Entity {
  @override
  final String id;
  String title;
  String descriptionMd;
  String? listId; // null => Inbox
  List<String> tags;
  int priority; // 0 none, 1 low, 2 medium, 3 high
  TaskStatus status;
  DateTime? startAt;
  DateTime? dueAt;
  bool isAllDay;
  int? effortMinutes;
  int consumedMinutes;
  DateTime? timerStartedAt; // running focus/stopwatch timer
  String? rrule; // RRULE subset, see Recurrence
  String repeatFrom; // 'due' | 'completion'
  List<Reminder> reminders;
  List<Subtask> subtasks;
  int? nagEveryMin; // re-notify every N min until acknowledged
  int? quadrantOverride; // 1..4 Eisenhower
  double sortOrder;
  DateTime createdAt;
  DateTime? completedAt;

  TaskItem({
    String? id,
    required this.title,
    this.descriptionMd = '',
    this.listId,
    List<String>? tags,
    this.priority = 0,
    this.status = TaskStatus.open,
    this.startAt,
    this.dueAt,
    this.isAllDay = false,
    this.effortMinutes,
    this.consumedMinutes = 0,
    this.timerStartedAt,
    this.rrule,
    this.repeatFrom = 'due',
    List<Reminder>? reminders,
    List<Subtask>? subtasks,
    this.nagEveryMin,
    this.quadrantOverride,
    double? sortOrder,
    DateTime? createdAt,
    this.completedAt,
  })  : id = id ?? newId(),
        tags = tags ?? [],
        reminders = reminders ?? [],
        subtasks = subtasks ?? [],
        sortOrder = sortOrder ?? nowMs().toDouble(),
        createdAt = createdAt ?? DateTime.now();

  int get subtasksDone => subtasks.where((s) => s.done).length;

  bool get isOpen => status == TaskStatus.open;
  bool get isDone => status == TaskStatus.done;

  /// Consumed minutes including a currently running timer.
  int get liveConsumedMinutes {
    final t = timerStartedAt;
    if (t == null) return consumedMinutes;
    return consumedMinutes + DateTime.now().difference(t).inMinutes;
  }

  int? get remainingEffortMinutes {
    final e = effortMinutes;
    if (e == null) return null;
    final r = e - liveConsumedMinutes;
    return r < 0 ? 0 : r;
  }

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'descriptionMd': descriptionMd,
        'listId': listId,
        'tags': tags,
        'priority': priority,
        'status': status.name,
        'startAt': _ms(startAt),
        'dueAt': _ms(dueAt),
        'isAllDay': isAllDay,
        'effortMinutes': effortMinutes,
        'consumedMinutes': consumedMinutes,
        'timerStartedAt': _ms(timerStartedAt),
        'rrule': rrule,
        'repeatFrom': repeatFrom,
        'reminders': reminders.map((r) => r.toJson()).toList(),
        'subtasks': subtasks.map((s) => s.toJson()).toList(),
        'nagEveryMin': nagEveryMin,
        'quadrantOverride': quadrantOverride,
        'sortOrder': sortOrder,
        'createdAt': _ms(createdAt),
        'completedAt': _ms(completedAt),
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  factory TaskItem.fromJson(Map<String, dynamic> j) => TaskItem(
        id: j['id'] as String,
        title: (j['title'] as String?) ?? '',
        descriptionMd: (j['descriptionMd'] as String?) ?? '',
        listId: j['listId'] as String?,
        tags: ((j['tags'] as List?) ?? const []).cast<String>().toList(),
        priority: (j['priority'] as num?)?.toInt() ?? 0,
        status: TaskStatus.values.asNameMap()[j['status']] ?? TaskStatus.open,
        startAt: _dt(j['startAt']),
        dueAt: _dt(j['dueAt']),
        isAllDay: (j['isAllDay'] as bool?) ?? false,
        effortMinutes: (j['effortMinutes'] as num?)?.toInt(),
        consumedMinutes: (j['consumedMinutes'] as num?)?.toInt() ?? 0,
        timerStartedAt: _dt(j['timerStartedAt']),
        rrule: j['rrule'] as String?,
        repeatFrom: (j['repeatFrom'] as String?) ?? 'due',
        reminders: ((j['reminders'] as List?) ?? const [])
            .map((e) => Reminder.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        subtasks: ((j['subtasks'] as List?) ?? const [])
            .map((e) => Subtask.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        nagEveryMin: (j['nagEveryMin'] as num?)?.toInt(),
        quadrantOverride: (j['quadrantOverride'] as num?)?.toInt(),
        sortOrder: (j['sortOrder'] as num?)?.toDouble(),
        createdAt: _dt(j['createdAt']),
        completedAt: _dt(j['completedAt']),
      )
        ..updatedAt = (j['updatedAt'] as num?)?.toInt() ?? 0
        ..deleted = (j['deleted'] as bool?) ?? false;

  TaskItem copy() => TaskItem.fromJson(toJson());
}

/// A list a.k.a. category ("Work", "Personal" ...).
class TaskList extends Entity {
  @override
  final String id;
  String name;
  int color;
  double sortOrder;

  /// Words in a task title that suggest this list (used by SmartParser).
  List<String> keywords;

  TaskList({
    String? id,
    required this.name,
    this.color = 0xFF4A90E2,
    double? sortOrder,
    List<String>? keywords,
  })  : id = id ?? newId(),
        sortOrder = sortOrder ?? nowMs().toDouble(),
        keywords = keywords ?? [];

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'color': color,
        'sortOrder': sortOrder,
        'keywords': keywords,
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  factory TaskList.fromJson(Map<String, dynamic> j) => TaskList(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? '',
        color: (j['color'] as num?)?.toInt() ?? 0xFF4A90E2,
        sortOrder: (j['sortOrder'] as num?)?.toDouble(),
        keywords: ((j['keywords'] as List?) ?? const []).cast<String>().toList(),
      )
        ..updatedAt = (j['updatedAt'] as num?)?.toInt() ?? 0
        ..deleted = (j['deleted'] as bool?) ?? false;
}

class Countdown extends Entity {
  @override
  final String id;
  String title;
  DateTime targetAt;
  bool repeatYearly;
  int color;

  Countdown({
    String? id,
    required this.title,
    required this.targetAt,
    this.repeatYearly = false,
    this.color = 0xFFE67E22,
  }) : id = id ?? newId();

  /// Next occurrence (handles yearly repeat such as birthdays).
  DateTime get nextTarget {
    if (!repeatYearly) return targetAt;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    var d = DateTime(now.year, targetAt.month, targetAt.day, targetAt.hour, targetAt.minute);
    if (d.isBefore(today)) {
      d = DateTime(now.year + 1, targetAt.month, targetAt.day, targetAt.hour, targetAt.minute);
    }
    return d;
  }

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'targetAt': _ms(targetAt),
        'repeatYearly': repeatYearly,
        'color': color,
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  factory Countdown.fromJson(Map<String, dynamic> j) => Countdown(
        id: j['id'] as String,
        title: (j['title'] as String?) ?? '',
        targetAt: _dt(j['targetAt']) ?? DateTime.now(),
        repeatYearly: (j['repeatYearly'] as bool?) ?? false,
        color: (j['color'] as num?)?.toInt() ?? 0xFFE67E22,
      )
        ..updatedAt = (j['updatedAt'] as num?)?.toInt() ?? 0
        ..deleted = (j['deleted'] as bool?) ?? false;
}

/// Free-form markdown note (checklists, bullets, numbered lists, headings...).
class Note extends Entity {
  @override
  final String id;
  String title;
  String bodyMd;
  bool pinned;
  DateTime createdAt;

  Note({String? id, this.title = '', this.bodyMd = '', this.pinned = false, DateTime? createdAt})
      : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now();

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'bodyMd': bodyMd,
        'pinned': pinned,
        'createdAt': _ms(createdAt),
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  factory Note.fromJson(Map<String, dynamic> j) => Note(
        id: j['id'] as String,
        title: (j['title'] as String?) ?? '',
        bodyMd: (j['bodyMd'] as String?) ?? '',
        pinned: (j['pinned'] as bool?) ?? false,
        createdAt: _dt(j['createdAt']),
      )
        ..updatedAt = (j['updatedAt'] as num?)?.toInt() ?? 0
        ..deleted = (j['deleted'] as bool?) ?? false;
}
