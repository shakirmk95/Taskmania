import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'common.dart';

String authMessage(Object e) {
  if (e is FirebaseAuthException) {
    return switch (e.code) {
      'invalid-email' => 'That email address looks wrong.',
      'user-disabled' => 'This account has been disabled.',
      'user-not-found' || 'wrong-password' || 'invalid-credential' => 'Email or password is incorrect.',
      'email-already-in-use' => 'An account already exists for this email. Try signing in.',
      'weak-password' => 'Please use a stronger password (at least 6 characters).',
      'network-request-failed' => 'No internet connection.',
      'too-many-requests' => 'Too many attempts. Please wait a bit and try again.',
      'operation-not-allowed' => 'Email/password sign-in is not enabled in Firebase.',
      _ => e.message ?? e.code,
    };
  }
  return '$e';
}

class SignInPage extends StatefulWidget {
  const SignInPage({super.key});
  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _register = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = FirebaseAuth.instance;
    try {
      if (_register) {
        final cred = await auth.createUserWithEmailAndPassword(
            email: _email.text.trim(), password: _pass.text);
        if (_name.text.trim().isNotEmpty) await cred.user?.updateDisplayName(_name.text.trim());
        await cred.user?.sendEmailVerification();
      } else {
        await auth.signInWithEmailAndPassword(email: _email.text.trim(), password: _pass.text);
      }
    } catch (e) {
      setState(() => _error = authMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter your email above first.');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) toast(context, 'Password reset email sent to $email');
    } catch (e) {
      setState(() => _error = authMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Icon(Icons.task_alt, size: 64, color: cs.primary),
                  const SizedBox(height: 8),
                  Text('Taskmania',
                      textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 4),
                  Text(_register ? 'Create your free account' : 'Sign in to sync your tasks',
                      textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 32),
                  if (_register) ...[
                    TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                          labelText: 'Name', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(
                        labelText: 'Email', prefixIcon: Icon(Icons.email_outlined), border: OutlineInputBorder()),
                    validator: (v) => (v ?? '').contains('@') ? null : 'Enter a valid email',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _pass,
                    obscureText: _obscure,
                    autofillHints: [_register ? AutofillHints.newPassword : AutofillHints.password],
                    onFieldSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                    validator: (v) => (v ?? '').length >= 6 ? null : 'At least 6 characters',
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: cs.error)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: _busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(_register ? 'Create account' : 'Sign in'),
                  ),
                  if (!_register)
                    TextButton(onPressed: _busy ? null : _forgot, child: const Text('Forgot password?')),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _register = !_register;
                              _error = null;
                            }),
                    child: Text(_register ? 'Already have an account? Sign in' : 'New here? Create an account'),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VerifyEmailPage extends StatefulWidget {
  final User user;
  const VerifyEmailPage({super.key, required this.user});
  @override
  State<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends State<VerifyEmailPage> {
  Timer? _poll;
  bool _sent = false;

  @override
  void initState() {
    super.initState();
    // Poll so the app continues automatically once the link is clicked.
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _check(silent: true));
  }

  Future<void> _check({bool silent = false}) async {
    try {
      await FirebaseAuth.instance.currentUser?.reload();
      final u = FirebaseAuth.instance.currentUser;
      if (u != null && u.emailVerified) {
        _poll?.cancel();
        await u.getIdToken(true); // refresh token so Firestore rules see email_verified
        AuthRefresh.instance.bump();
      } else if (!silent && mounted) {
        toast(context, 'Not verified yet. Check your inbox (and spam folder).');
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.mark_email_unread_outlined, size: 64),
              const SizedBox(height: 16),
              Text('Verify your email', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text('We sent a verification link to\n${widget.user.email}',
                  textAlign: TextAlign.center),
              const SizedBox(height: 24),
              FilledButton(onPressed: () => _check(), child: const Text("I've verified")),
              TextButton(
                onPressed: _sent
                    ? null
                    : () async {
                        await widget.user.sendEmailVerification();
                        setState(() => _sent = true);
                        if (context.mounted) toast(context, 'Verification email sent again');
                      },
                child: Text(_sent ? 'Email sent' : 'Resend email'),
              ),
              TextButton(onPressed: () => FirebaseAuth.instance.signOut(), child: const Text('Use another account')),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Lets the verify page tell the auth gate to re-evaluate (FirebaseAuth doesn't emit on reload()).
class AuthRefresh extends ChangeNotifier {
  AuthRefresh._();
  static final instance = AuthRefresh._();
  void bump() => notifyListeners();
}
