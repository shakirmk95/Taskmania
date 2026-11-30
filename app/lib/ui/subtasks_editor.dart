import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';

/// Checklist of a task: tick, rename inline, drag to reorder, delete, add.
/// Edits [subtasks] in place and calls [onChanged] after each change.
class SubtasksEditor extends StatefulWidget {
  final List<Subtask> subtasks;
  final VoidCallback onChanged;
  const SubtasksEditor({super.key, required this.subtasks, required this.onChanged});

  @override
  State<SubtasksEditor> createState() => _SubtasksEditorState();
}

class _SubtasksEditorState extends State<SubtasksEditor> {
  final _controllers = <String, TextEditingController>{};
  final _add = TextEditingController();
  final _addFocus = FocusNode();

  List<Subtask> get _items => widget.subtasks;

  TextEditingController _ctl(Subtask s) =>
      _controllers.putIfAbsent(s.id, () => TextEditingController(text: s.title));

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _add.dispose();
    _addFocus.dispose();
    super.dispose();
  }

  void _change(VoidCallback f) {
    setState(f);
    widget.onChanged();
  }

  void _submitNew(String v) {
    // Pasting several lines adds one subtask per line.
    final lines = v.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lines.isEmpty) return;
    _change(() => _items.addAll(lines.map((l) => Subtask(title: l))));
    _add.clear();
    _addFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_items.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: LinearProgressIndicator(
            value: _items.where((s) => s.done).length / _items.length,
            minHeight: 3,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorderItem: (from, to) => _change(() => _items.insert(to, _items.removeAt(from))),
        children: [
          for (var i = 0; i < _items.length; i++)
            Row(key: ValueKey(_items[i].id), children: [
              ReorderableDragStartListener(
                index: i,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.drag_indicator, size: 18, color: cs.outline),
                ),
              ),
              Checkbox(
                value: _items[i].done,
                visualDensity: VisualDensity.compact,
                onChanged: (v) => _change(() => _items[i].done = v ?? false),
              ),
              Expanded(
                child: TextField(
                  controller: _ctl(_items[i]),
                  maxLines: null,
                  textCapitalization: TextCapitalization.sentences,
                  style: _items[i].done ? TextStyle(decoration: TextDecoration.lineThrough, color: cs.outline) : null,
                  decoration: const InputDecoration(border: InputBorder.none, isDense: true),
                  onChanged: (v) {
                    _items[i].title = v;
                    widget.onChanged();
                  },
                ),
              ),
              IconButton(
                tooltip: 'Remove',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => _change(() => _controllers.remove(_items.removeAt(i).id)?.dispose()),
              ),
            ]),
        ],
      ),
      Row(children: [
        const SizedBox(width: 26),
        Icon(Icons.add, size: 20, color: cs.primary),
        const SizedBox(width: 12),
        Expanded(
          child: TextField(
            controller: _add,
            focusNode: _addFocus,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(hintText: 'Add subtask', border: InputBorder.none, isDense: true),
            onSubmitted: _submitNew,
            onTapOutside: (_) {
              if (_add.text.trim().isNotEmpty) _submitNew(_add.text);
            },
          ),
        ),
      ]),
    ]);
  }
}
