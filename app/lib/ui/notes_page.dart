import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../domain/models.dart';
import 'common.dart';
import 'markdown.dart';

/// Markdown notes: checklists, bullets, numbered lists, headings, paragraphs.
class NotesPage extends StatelessWidget {
  const NotesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repoOf(context);
    final notes = repo.notes.values.toList()
      ..sort((a, b) => a.pinned != b.pinned ? (a.pinned ? -1 : 1) : b.updatedAt.compareTo(a.updatedAt));
    return Scaffold(
      body: notes.isEmpty
          ? const EmptyState(Icons.sticky_note_2_outlined, 'Notes support checklists, bullet & numbered lists,\nheadings and paragraphs.')
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
              itemCount: notes.length,
              itemBuilder: (c, i) {
                final n = notes[i];
                final total = RegExp(r'^\s*[-*+]\s+\[( |x|X)\]', multiLine: true).allMatches(n.bodyMd).length;
                final done = RegExp(r'^\s*[-*+]\s+\[(x|X)\]', multiLine: true).allMatches(n.bodyMd).length;
                return Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _open(context, n),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          if (n.pinned) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.push_pin, size: 16)),
                          Expanded(
                            child: Text(n.title.isEmpty ? 'Untitled' : n.title,
                                style: Theme.of(context).textTheme.titleMedium),
                          ),
                          if (total > 0) Text('$done/$total', style: Theme.of(context).textTheme.labelMedium),
                        ]),
                        if (n.bodyMd.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          ClipRect(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 120),
                              child: IgnorePointer(child: MarkdownView(n.bodyMd)),
                            ),
                          ),
                        ],
                      ]),
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'note-add',
        onPressed: () => _open(context, Note()),
        child: const Icon(Icons.note_add_outlined),
      ),
    );
  }

  void _open(BuildContext context, Note n) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => NoteEditorPage(note: n)));
}

class NoteEditorPage extends StatefulWidget {
  final Note note;
  const NoteEditorPage({super.key, required this.note});
  @override
  State<NoteEditorPage> createState() => _NoteEditorPageState();
}

class _NoteEditorPageState extends State<NoteEditorPage> {
  late final Note n = widget.note;
  late final _title = TextEditingController(text: n.title);
  Timer? _autosave;
  bool _dirty = false;
  bool _deleted = false;

  void _changed() {
    _dirty = true;
    _autosave?.cancel();
    _autosave = Timer(const Duration(seconds: 2), _save);
  }

  Future<void> _save() async {
    if (!_dirty || _deleted) return;
    n.title = _title.text.trim();
    if (n.title.isEmpty && n.bodyMd.trim().isEmpty) return;
    _dirty = false;
    await AppScope.repoOf(context).saveNote(n);
  }

  @override
  void dispose() {
    _autosave?.cancel();
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repoOf(context);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _save();
      },
      child: Scaffold(
        appBar: AppBar(actions: [
          IconButton(
            tooltip: n.pinned ? 'Unpin' : 'Pin',
            icon: Icon(n.pinned ? Icons.push_pin : Icons.push_pin_outlined),
            onPressed: () => setState(() {
              n.pinned = !n.pinned;
              _changed();
            }),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              if (!await confirm(context, 'Delete this note?')) return;
              _deleted = true;
              if (repo.notes.containsKey(n.id)) await repo.deleteNote(n);
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ]),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
          TextField(
            controller: _title,
            onChanged: (_) => _changed(),
            style: Theme.of(context).textTheme.headlineSmall,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Title', border: InputBorder.none),
          ),
          MarkdownEditor(
            initial: n.bodyMd,
            startInPreview: n.bodyMd.isNotEmpty,
            onChanged: (v) {
              n.bodyMd = v;
              _changed();
            },
          ),
        ]),
      ),
    );
  }
}
