import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../app_scope.dart';
import '../data/repository.dart';
import '../domain/smart_parser.dart';
import 'common.dart';

/// Bottom sheet for fast capture. Parses the text live and shows what was understood.
Future<void> showQuickAdd(BuildContext context,
    {String? listId, String? tag, DateTime? defaultDue, bool startVoice = false}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => QuickAddSheet(listId: listId, tag: tag, defaultDue: defaultDue, startVoice: startVoice),
  );
}

class QuickAddSheet extends StatefulWidget {
  final String? listId;
  final String? tag;
  final DateTime? defaultDue;
  final bool startVoice;

  /// Explicit repository (standalone quick-add window); defaults to the app session's.
  final Repository? repo;

  /// Called after a task is added.
  final VoidCallback? onAdded;

  /// Replaces Navigator.pop when the sheet should close.
  final VoidCallback? onClose;
  const QuickAddSheet({
    super.key,
    this.listId,
    this.tag,
    this.defaultDue,
    this.startVoice = false,
    this.repo,
    this.onAdded,
    this.onClose,
  });
  @override
  State<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<QuickAddSheet> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  final _speech = SpeechToText();
  bool _listening = false;
  ParsedTask? _parsed;
  int _added = 0;

  @override
  void initState() {
    super.initState();
    if (widget.startVoice) WidgetsBinding.instance.addPostFrameCallback((_) => _voice());
  }

  @override
  void dispose() {
    _speech.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Repository get _repo => widget.repo ?? AppScope.repoOf(context);

  void _close() => widget.onClose != null ? widget.onClose!() : Navigator.pop(context);

  void _onChanged(String v) => setState(() => _parsed = v.trim().isEmpty ? null : SmartParser.parse(v));

  Future<void> _submit({bool close = false}) async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      if (close) _close();
      return;
    }
    final repo = _repo;
    final p = SmartParser.parse(text);
    if (p.dueAt == null && p.startAt == null && widget.defaultDue != null) {
      p.dueAt = widget.defaultDue;
      p.isAllDay = true;
    }
    await repo.addParsed(p, fallbackListId: widget.listId, extraTags: [if (widget.tag != null) widget.tag!]);
    _ctrl.clear();
    setState(() {
      _parsed = null;
      _added++;
    });
    widget.onAdded?.call();
    if (close && mounted) _close();
  }

  Future<void> _voice() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    final ok = await _speech.initialize(
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) setState(() => _listening = false);
      },
      onError: (e) {
        if (mounted) {
          setState(() => _listening = false);
          toast(context, 'Voice input error: ${e.errorMsg}');
        }
      },
    );
    if (!ok) {
      if (mounted) toast(context, 'Speech recognition is not available on this device');
      return;
    }
    setState(() => _listening = true);
    await _speech.listen(
      onResult: (SpeechRecognitionResult r) {
        _ctrl.text = r.recognizedWords;
        _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
        _onChanged(_ctrl.text);
      },
      listenOptions: SpeechListenOptions(partialResults: true, cancelOnError: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final repo = _repo;
    final p = _parsed;
    String? guessedList;
    if (p != null && p.listName == null && widget.listId == null) {
      final id = repo.guesser.guess(p.title, repo.sortedLists);
      if (id != null) guessedList = repo.lists[id]?.name;
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: _ctrl,
              focusNode: _focus,
              autofocus: !widget.startVoice,
              onChanged: _onChanged,
              onSubmitted: (_) => _submit(),
              textInputAction: TextInputAction.send,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: _listening ? 'Listening…' : 'e.g. Pay rent every month on 1st 9am !high #bills',
                border: const OutlineInputBorder(),
                suffixIcon: !voiceSupported
                    ? null
                    : IconButton(
                  icon: Icon(_listening ? Icons.mic : Icons.mic_none, color: _listening ? cs.error : null),
                  tooltip: 'Voice input',
                  onPressed: _voice,
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (p != null)
              Wrap(spacing: 6, runSpacing: 6, children: [
                Chip(
                  avatar: const Icon(Icons.title, size: 16),
                  label: Text(p.title, overflow: TextOverflow.ellipsis),
                  visualDensity: VisualDensity.compact,
                ),
                for (final r in p.recognised)
                  Chip(label: Text(r), visualDensity: VisualDensity.compact, backgroundColor: cs.secondaryContainer),
                if (guessedList != null)
                  Chip(
                    avatar: const Icon(Icons.auto_awesome, size: 16),
                    label: Text('List: $guessedList'),
                    visualDensity: VisualDensity.compact,
                    backgroundColor: cs.tertiaryContainer,
                  ),
              ])
            else
              Text(
                'Tips: today · tmrw 5pm · next fri · 12 dec · in 2 hours · every weekday · from 2pm to 4pm · '
                'for 2h · !high · #tag · ~List · remind me 30m before',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            const SizedBox(height: 8),
            Row(children: [
              if (_added > 0) Text('$_added added', style: TextStyle(color: cs.primary)),
              const Spacer(),
              TextButton(onPressed: () => _submit(), child: const Text('Add & next')),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => _submit(close: true), child: const Text('Add')),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// speech_to_text has no Linux backend; desktop voice input is not available yet.
bool get voiceSupported => Platform.isAndroid;
