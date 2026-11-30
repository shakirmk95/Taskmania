import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../backend/backend.dart';
import '../domain/models.dart';
import '../services/calendar_sync.dart';
import 'auth_pages.dart';

/// Every Firestore collection a user can have (see firebase/firestore.rules).
const _allCollections = [...Collections.all, 'settings', 'tags', 'timeLogs', 'calendarLinks'];

/// Asks for the password, then deletes all of the user's data on every device and the account.
Future<void> showDeleteAccountDialog(BuildContext context) async {
  final scope = AppScope.of(context);
  final deleted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DeleteAccountDialog(scope: scope),
  );
  if (deleted == true && context.mounted) {
    Navigator.popUntil(context, (r) => r.isFirst);
  }
}

class _DeleteAccountDialog extends StatefulWidget {
  final AppScope scope;
  const _DeleteAccountDialog({required this.scope});
  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _pw = TextEditingController();
  bool _busy = false;
  String? _error;
  String _step = '';

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final session = widget.scope.session;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      setState(() => _step = 'Checking your password…');
      await Backend.auth.reauthenticate(_pw.text);
      // Stop syncing first, so nothing local is pushed back while the cloud copy is deleted.
      await session.sync.stop();
      setState(() => _step = 'Deleting your tasks, lists and notes…');
      await Backend.store.deleteAll(session.user.uid, _allCollections);
      await CalendarSync.removeAll(session.repo);
      await session.store.clearAll();
      setState(() => _step = 'Deleting your account…');
      await Backend.auth.deleteAccount(); // signs out; the app returns to the sign-in screen
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      // A wrong password stops before anything is deleted; later failures leave a signed-in
      // account whose data may be partly gone, so sync is restarted to keep the app usable.
      if (session.sync.isStopped) await session.sync.start();
      setState(() {
        _busy = false;
        _step = '';
        _error = e is AuthError ? authMessage(e) : 'Could not delete the account: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final email = widget.scope.session.user.email ?? '';
    return AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: cs.error),
      title: const Text('Delete account?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('This permanently deletes $email and all its tasks, lists, notes and countdowns on '
            'every device. It cannot be undone.'),
        const SizedBox(height: 16),
        TextField(
          controller: _pw,
          enabled: !_busy,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Password',
            border: const OutlineInputBorder(),
            errorText: _error,
            errorMaxLines: 3,
          ),
          onSubmitted: (_) => _busy ? null : _delete(),
        ),
        if (_busy) ...[
          const SizedBox(height: 16),
          Row(children: [
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Expanded(child: Text(_step)),
          ]),
        ],
      ]),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: _busy ? null : _delete,
          child: const Text('Delete'),
        ),
      ],
    );
  }
}
