import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background.dart';
import 'data/local_store.dart';
import 'data/repository.dart';
import 'services/calendar_sync.dart';
import 'services/notifications.dart';
import 'services/settings.dart';
import 'services/widget_sync.dart';
import 'ui/quick_add.dart';

/// Standalone, translucent quick-add window launched from the home-screen widget
/// (Android `QuickAddActivity`, Dart entry point `quickAddMain`). Works on the local database
/// only and asks WorkManager to push the new tasks to Firestore.
Future<void> runQuickAddApp(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(QuickAddApp(startVoice: args.contains('voice')));
}

class QuickAddApp extends StatelessWidget {
  final bool startVoice;
  const QuickAddApp({super.key, required this.startVoice});

  ThemeData _theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4772FA), brightness: b),
        useMaterial3: true,
      );

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        color: Colors.transparent,
        home: _QuickAddHost(startVoice: startVoice),
      );
}

class _QuickAddHost extends StatefulWidget {
  final bool startVoice;
  const _QuickAddHost({required this.startVoice});
  @override
  State<_QuickAddHost> createState() => _QuickAddHostState();
}

class _QuickAddHostState extends State<_QuickAddHost> {
  LocalStore? _store;
  Repository? _repo;
  bool _loading = true;
  bool _closing = false;
  int _added = 0;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final uid = prefs.getString('lastUid');
    if (uid != null) {
      _store = await LocalStore.open(uid);
      _repo = Repository(_store!, uid);
      await _repo!.load();
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _onAdded() async {
    _added++;
    final repo = _repo!;
    await WidgetSync.publish(repo);
    final n = NotificationService.instance;
    await n.init(background: true);
    final settings = await AppSettings.load();
    n.repo = repo;
    n.settings = settings;
    await n.rescheduleNow();
    n.repo = null;
    await CalendarSync.export(repo, settings);
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    if (_added > 0) {
      await BackgroundJobs.initWorkmanager();
      await BackgroundJobs.requestSyncSoon();
    }
    await _store?.close();
    await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => _close(),
      child: Scaffold(
        backgroundColor: Colors.black.withValues(alpha: 0.35),
        body: Stack(children: [
          Positioned.fill(child: GestureDetector(onTap: _close)),
          Align(
            alignment: Alignment.bottomCenter,
            child: Material(
              elevation: 8,
              color: Theme.of(context).colorScheme.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.only(top: 16),
                child: _loading
                    ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))
                    : _repo == null
                        ? _signedOut()
                        : QuickAddSheet(
                            repo: _repo,
                            startVoice: widget.startVoice,
                            onAdded: _onAdded,
                            onClose: _close,
                          ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _signedOut() => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_outline, size: 40),
            const SizedBox(height: 8),
            const Text('Open Taskmania and sign in first.'),
            const SizedBox(height: 12),
            FilledButton(onPressed: _close, child: const Text('OK')),
          ]),
        ),
      );
}
