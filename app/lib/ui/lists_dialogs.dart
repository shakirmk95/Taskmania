import 'package:material_ui/material_ui.dart';

import '../data/repository.dart';
import '../domain/models.dart';
import 'common.dart';

const listColors = [
  0xFF3F7DE8, 0xFF2BB673, 0xFFF2994A, 0xFF9B51E0, 0xFFEB5757, 0xFF00A3BF, 0xFFB7950B, 0xFF6D4C41,
  0xFFE91E63, 0xFF607D8B,
];

/// Create (list == null) or edit a list, including its auto-categorisation keywords.
Future<void> editListDialog(BuildContext context, Repository repo, TaskList? list) async {
  final name = TextEditingController(text: list?.name ?? '');
  final keywords = TextEditingController(text: list?.keywords.join(', ') ?? '');
  var color = list?.color ?? listColors[repo.lists.length % listColors.length];

  final action = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(list == null ? 'New list' : 'Edit list'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: name,
              autofocus: list == null,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: keywords,
              decoration: const InputDecoration(
                labelText: 'Keywords (comma separated)',
                helperText: 'Tasks whose title contains these words\nare filed here automatically',
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final col in listColors)
                GestureDetector(
                  onTap: () => setS(() => color = col),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Color(col),
                      shape: BoxShape.circle,
                      border: color == col ? Border.all(width: 3, color: Theme.of(c).colorScheme.onSurface) : null,
                    ),
                  ),
                ),
            ]),
          ]),
        ),
        actions: [
          if (list != null)
            TextButton(onPressed: () => Navigator.pop(c, 'delete'), child: const Text('Delete')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, 'save'), child: const Text('Save')),
        ],
      ),
    ),
  );

  if (action == 'save' && name.text.trim().isNotEmpty) {
    final l = list ?? TaskList(name: name.text.trim());
    l
      ..name = name.text.trim()
      ..color = color
      ..keywords = keywords.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    await repo.saveList(l);
  } else if (action == 'delete' && list != null && context.mounted) {
    if (await confirm(context, 'Delete "${list.name}"? Its tasks move to the Inbox.')) {
      await repo.deleteList(list);
    }
  }
}
