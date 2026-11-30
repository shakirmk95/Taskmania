import 'package:material_ui/material_ui.dart';

/// Lightweight Markdown support for notes and task descriptions:
/// headings (#, ##, ###), checklists (- [ ] / - [x]), bullets (- or *), numbered lists (1.),
/// quotes (>), fenced code (```), paragraphs and inline **bold**, *italic*, `code`, ~~strike~~.
/// Checklist boxes in the preview are tappable and edit the source text.
class MarkdownView extends StatelessWidget {
  final String source;
  final ValueChanged<String>? onChanged; // when set, checkboxes are interactive
  const MarkdownView(this.source, {super.key, this.onChanged});

  static final _check = RegExp(r'^(\s*)[-*+]\s+\[( |x|X)\]\s?(.*)$');
  static final _bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final _numbered = RegExp(r'^(\s*)(\d+)[.)]\s+(.*)$');
  static final _heading = RegExp(r'^(#{1,6})\s+(.*)$');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final lines = source.split('\n');
    final children = <Widget>[];
    var inCode = false;
    final code = StringBuffer();

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trimLeft().startsWith('```')) {
        if (inCode) {
          children.add(Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
            child: Text(code.toString().trimRight(), style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
          ));
          code.clear();
        }
        inCode = !inCode;
        continue;
      }
      if (inCode) {
        code.writeln(line);
        continue;
      }
      if (line.trim().isEmpty) {
        children.add(const SizedBox(height: 6));
        continue;
      }
      Match? m;
      if ((m = _check.firstMatch(line)) != null) {
        final checked = m!.group(2)!.toLowerCase() == 'x';
        final indent = m.group(1)!.length * 8.0;
        final idx = i;
        children.add(Padding(
          padding: EdgeInsets.only(left: indent),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 32,
              height: 28,
              child: Checkbox(
                value: checked,
                visualDensity: VisualDensity.compact,
                onChanged: onChanged == null
                    ? null
                    : (v) {
                        final ls = source.split('\n');
                        ls[idx] = ls[idx].replaceFirst(RegExp(r'\[( |x|X)\]'), v == true ? '[x]' : '[ ]');
                        onChanged!(ls.join('\n'));
                      },
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text.rich(
                  inline(m.group(3)!, theme),
                  style: checked
                      ? TextStyle(decoration: TextDecoration.lineThrough, color: cs.outline)
                      : null,
                ),
              ),
            ),
          ]),
        ));
      } else if ((m = _heading.firstMatch(line)) != null) {
        final level = m!.group(1)!.length;
        final style = switch (level) {
          1 => theme.textTheme.headlineSmall,
          2 => theme.textTheme.titleLarge,
          _ => theme.textTheme.titleMedium,
        };
        children.add(Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          child: Text.rich(inline(m.group(2)!, theme), style: style?.copyWith(fontWeight: FontWeight.w600)),
        ));
      } else if ((m = _bullet.firstMatch(line)) != null) {
        children.add(_listItem('•', m!.group(1)!.length, m.group(2)!, theme));
      } else if ((m = _numbered.firstMatch(line)) != null) {
        children.add(_listItem('${m!.group(2)}.', m.group(1)!.length, m.group(3)!, theme));
      } else if (line.startsWith('>')) {
        children.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.primary, width: 3))),
          child: Text.rich(inline(line.substring(1).trim(), theme),
              style: TextStyle(fontStyle: FontStyle.italic, color: cs.onSurfaceVariant)),
        ));
      } else if (RegExp(r'^\s*(-{3,}|\*{3,})\s*$').hasMatch(line)) {
        children.add(const Divider());
      } else {
        children.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text.rich(inline(line, theme)),
        ));
      }
    }
    if (inCode && code.isNotEmpty) children.add(Text(code.toString()));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  Widget _listItem(String marker, int indentChars, String text, ThemeData theme) => Padding(
        padding: EdgeInsets.only(left: 6 + indentChars * 8.0, top: 1, bottom: 1),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 22, child: Text(marker)),
          Expanded(child: Text.rich(inline(text, theme))),
        ]),
      );

  static final _inlineRe = RegExp(r'(\*\*(.+?)\*\*)|(~~(.+?)~~)|(`(.+?)`)|(\*(.+?)\*)|(_(.+?)_)');

  static TextSpan inline(String text, ThemeData theme) {
    final spans = <InlineSpan>[];
    var pos = 0;
    for (final m in _inlineRe.allMatches(text)) {
      if (m.start > pos) spans.add(TextSpan(text: text.substring(pos, m.start)));
      if (m.group(1) != null) {
        spans.add(TextSpan(text: m.group(2), style: const TextStyle(fontWeight: FontWeight.bold)));
      } else if (m.group(3) != null) {
        spans.add(TextSpan(text: m.group(4), style: const TextStyle(decoration: TextDecoration.lineThrough)));
      } else if (m.group(5) != null) {
        spans.add(TextSpan(
            text: m.group(6),
            style: TextStyle(fontFamily: 'monospace', backgroundColor: theme.colorScheme.surfaceContainerHighest)));
      } else {
        spans.add(TextSpan(text: m.group(8) ?? m.group(10), style: const TextStyle(fontStyle: FontStyle.italic)));
      }
      pos = m.end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return TextSpan(children: spans);
  }
}

/// Edit/preview Markdown field with a formatting toolbar.
class MarkdownEditor extends StatefulWidget {
  final String initial;
  final ValueChanged<String> onChanged;
  final String hint;
  final bool startInPreview;
  const MarkdownEditor({
    super.key,
    required this.initial,
    required this.onChanged,
    this.hint = 'Notes… (supports checklists, bullets, numbered lists, headings)',
    this.startInPreview = false,
  });

  @override
  State<MarkdownEditor> createState() => _MarkdownEditorState();
}

class _MarkdownEditorState extends State<MarkdownEditor> {
  late final TextEditingController ctrl = TextEditingController(text: widget.initial);
  late bool preview = widget.startInPreview && widget.initial.trim().isNotEmpty;

  void _changed() => widget.onChanged(ctrl.text);

  /// Toggle a line prefix (e.g. "- [ ] ") on the current line(s).
  void _prefix(String prefix) {
    final text = ctrl.text;
    final sel = ctrl.selection.isValid ? ctrl.selection : TextSelection.collapsed(offset: text.length);
    final lineStart = text.lastIndexOf('\n', sel.start == 0 ? 0 : sel.start - 1) + 1;
    var lineEnd = text.indexOf('\n', sel.end);
    if (lineEnd < 0) lineEnd = text.length;
    final block = text.substring(lineStart, lineEnd);
    final strip = RegExp(r'^(\s*)([-*+]\s+\[( |x|X)\]\s|[-*+]\s|\d+[.)]\s|#{1,3}\s|>\s?)');
    var n = 0;
    final newBlock = block.split('\n').map((l) {
      final had = l.trimLeft().startsWith(prefix.trim()) && prefix.isNotEmpty;
      final base = l.replaceFirst(strip, r'');
      n++;
      if (had) return base;
      final p = prefix == '1. ' ? '$n. ' : prefix;
      return '$p$base';
    }).join('\n');
    ctrl.value = TextEditingValue(
      text: text.replaceRange(lineStart, lineEnd, newBlock),
      selection: TextSelection.collapsed(offset: lineStart + newBlock.length),
    );
    _changed();
  }

  void _wrap(String mark) {
    final sel = ctrl.selection;
    if (!sel.isValid) return;
    final text = ctrl.text;
    final inner = sel.textInside(text);
    ctrl.value = TextEditingValue(
      text: text.replaceRange(sel.start, sel.end, '$mark$inner$mark'),
      selection: TextSelection.collapsed(offset: sel.end + mark.length * (inner.isEmpty ? 1 : 2)),
    );
    _changed();
  }

  /// Continue lists on Enter.
  void _onTextChanged(String v) {
    final sel = ctrl.selection;
    if (sel.isValid && sel.isCollapsed && sel.start > 0 && v[sel.start - 1] == '\n') {
      final prevStart = v.lastIndexOf('\n', sel.start - 2) + 1;
      final prev = v.substring(prevStart, sel.start - 1);
      final m = RegExp(r'^(\s*)([-*+]\s+\[( |x|X)\]\s|[-*+]\s|(\d+)[.)]\s)(.*)$').firstMatch(prev);
      if (m != null) {
        if (m.group(5)!.trim().isEmpty) {
          // empty list item: end the list
          final nv = v.replaceRange(prevStart, sel.start, '\n');
          ctrl.value = TextEditingValue(text: nv, selection: TextSelection.collapsed(offset: prevStart + 1));
        } else {
          var marker = m.group(2)!;
          if (m.group(4) != null) marker = '${int.parse(m.group(4)!) + 1}. ';
          if (marker.contains('[')) marker = '- [ ] ';
          final ins = '${m.group(1)}$marker';
          ctrl.value = TextEditingValue(
            text: v.replaceRange(sel.start, sel.start, ins),
            selection: TextSelection.collapsed(offset: sel.start + ins.length),
          );
        }
      }
    }
    _changed();
  }

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        if (!preview) ...[
          _tb(Icons.check_box_outlined, 'Checklist', () => _prefix('- [ ] ')),
          _tb(Icons.format_list_bulleted, 'Bullets', () => _prefix('- ')),
          _tb(Icons.format_list_numbered, 'Numbered', () => _prefix('1. ')),
          _tb(Icons.title, 'Heading', () => _prefix('## ')),
          _tb(Icons.format_bold, 'Bold', () => _wrap('**')),
          _tb(Icons.format_italic, 'Italic', () => _wrap('*')),
        ],
        const Spacer(),
        TextButton.icon(
          onPressed: () => setState(() => preview = !preview),
          icon: Icon(preview ? Icons.edit : Icons.visibility, size: 18),
          label: Text(preview ? 'Edit' : 'Preview'),
        ),
      ]),
      if (preview)
        GestureDetector(
          onDoubleTap: () => setState(() => preview = false),
          child: Container(
            padding: const EdgeInsets.all(12),
            constraints: const BoxConstraints(minHeight: 80),
            decoration: BoxDecoration(
                border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)),
            child: ctrl.text.trim().isEmpty
                ? Text('Nothing here yet', style: TextStyle(color: cs.outline))
                : MarkdownView(ctrl.text, onChanged: (v) {
                    setState(() => ctrl.text = v);
                    _changed();
                  }),
          ),
        )
      else
        TextField(
          controller: ctrl,
          onChanged: _onTextChanged,
          maxLines: null,
          minLines: 5,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(hintText: widget.hint, border: const OutlineInputBorder()),
        ),
    ]);
  }

  Widget _tb(IconData i, String tip, VoidCallback f) =>
      IconButton(icon: Icon(i, size: 20), tooltip: tip, onPressed: f, visualDensity: VisualDensity.compact);
}
