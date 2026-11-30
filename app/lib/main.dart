import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:home_widget/home_widget.dart';

import 'app_scope.dart';
import 'background.dart';
import 'firebase_options.dart';
import 'quick_add_app.dart';
import 'services/notifications.dart';
import 'services/settings.dart';
import 'services/widget_sync.dart';
import 'ui/auth_pages.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: FirebaseConfig.android);
  final settings = await AppSettings.load();
  await NotificationService.instance.init();
  await BackgroundJobs.initWorkmanager();
  await HomeWidget.registerInteractivityCallback(widgetInteraction);
  if (settings.keepRunning) await NotificationService.instance.startKeepAlive();
  runApp(TaskmaniaApp(settings: settings));
}

/// Entry point of the translucent quick-add window opened from the home-screen widget.
@pragma('vm:entry-point')
Future<void> quickAddMain(List<String> args) => runQuickAddApp(args);

/// Root: tracks auth state and owns the per-user [Session]. [AppScope] wraps the whole
/// [MaterialApp] so every pushed route (editor, settings, search) can reach the session.
class TaskmaniaApp extends StatefulWidget {
  final AppSettings settings;
  const TaskmaniaApp({super.key, required this.settings});
  @override
  State<TaskmaniaApp> createState() => _TaskmaniaAppState();
}

class _TaskmaniaAppState extends State<TaskmaniaApp> {
  StreamSubscription<User?>? _sub;
  User? _user;
  bool _authKnown = false;
  Session? _session;
  Object? _error;
  Future<void> _queue = Future.value();

  AppSettings get settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _sub = FirebaseAuth.instance.userChanges().listen(_onUser);
    AuthRefresh.instance.addListener(_refresh);
  }

  @override
  void dispose() {
    _sub?.cancel();
    AuthRefresh.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => _onUser(FirebaseAuth.instance.currentUser);

  // Serialise auth events so two quick emissions never open two sessions.
  Future<void> _onUser(User? u) => _queue = _queue.then((_) => _handleUser(u)).catchError((_) {});

  Future<void> _handleUser(User? u) async {
    _authKnown = true;
    final prev = _session;
    if (u == null || !u.emailVerified) {
      if (prev != null) {
        setState(() => _session = null);
        await prev.close(settings, signedOut: u == null);
      }
      if (u == null) {
        // signed out: clear widgets, background work and the local-user pointer
        await settings.prefs.remove('lastUid');
        await WidgetSync.signedOut();
        await BackgroundJobs.cancelAll();
        await NotificationService.instance.stopKeepAlive();
      }
      if (mounted) setState(() => _user = u);
      return;
    }
    if (prev != null && prev.user.uid == u.uid) {
      if (mounted) setState(() => _user = u);
      return;
    }
    try {
      if (prev != null) {
        setState(() => _session = null);
        await prev.close(settings);
      }
      final s = await Session.open(u, settings);
      if (!settings.askedPermissions) {
        await NotificationService.instance.requestPermissions();
        await settings.setBool('askedPermissions', true);
      }
      if (mounted) {
        setState(() {
          _user = u;
          _session = s;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  ThemeData _theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4772FA), brightness: b),
        useMaterial3: true,
      );

  Widget _home() {
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Could not open your data:\n$_error', textAlign: TextAlign.center),
              TextButton(
                onPressed: () {
                  setState(() => _error = null);
                  FirebaseAuth.instance.signOut();
                },
                child: const Text('Sign out'),
              ),
            ]),
          ),
        ),
      );
    }
    final u = _user;
    if (!_authKnown) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (u == null) return const SignInPage();
    if (!u.emailVerified) return VerifyEmailPage(user: u);
    if (_session == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return const HomePage();
  }

  @override
  Widget build(BuildContext context) {
    final app = ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: 'Taskmania',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: switch (settings.themeMode) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        // Changing the key resets navigation when the signed-in user changes.
        home: KeyedSubtree(key: ValueKey(_session?.user.uid ?? _user?.uid ?? '-'), child: _home()),
      ),
    );
    final s = _session;
    return s == null ? app : AppScope(settings: settings, session: s, child: app);
  }
}
