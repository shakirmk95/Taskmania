import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'firebase_backend.dart';
import 'rest_backend.dart';

/// The signed-in account, independent of the Firebase client in use.
class AppUser {
  final String uid;
  final String? email;
  final String? displayName;
  final bool emailVerified;
  const AppUser({required this.uid, this.email, this.displayName, this.emailVerified = false});

  @override
  bool operator ==(Object other) =>
      other is AppUser &&
      other.uid == uid &&
      other.email == email &&
      other.displayName == displayName &&
      other.emailVerified == emailVerified;
  @override
  int get hashCode => Object.hash(uid, email, displayName, emailVerified);
}

/// Auth failure with FirebaseAuth-style codes ('invalid-credential', 'email-already-in-use', ...).
class AuthError implements Exception {
  final String code;
  final String? message;
  const AuthError(this.code, [this.message]);
  @override
  String toString() => message ?? code;
}

abstract class AuthBackend {
  AppUser? get currentUser;

  /// Emits the current user first, then every sign-in/out or profile change.
  Stream<AppUser?> userChanges();
  Future<void> signIn(String email, String password);
  Future<void> register(String email, String password, {String? displayName});
  Future<void> sendEmailVerification();
  Future<void> sendPasswordReset(String email);

  /// Re-reads the account (e.g. after the verification link was clicked) and refreshes the token.
  Future<AppUser?> reload();
  Future<void> signOut();

  /// Confirms the password; Firebase only deletes accounts that signed in recently.
  Future<void> reauthenticate(String password);

  /// Deletes the signed-in account itself (its data must be deleted first), then signs out.
  Future<void> deleteAccount();
}

/// A document read from Firestore: its data without `syncedAt`, plus the server time it was written.
class RemoteDoc {
  final String id;
  final Map<String, dynamic> data;
  final int syncedAtUs; // microseconds since epoch, 0 if missing
  const RemoteDoc(this.id, this.data, this.syncedAtUs);
}

/// `users/{uid}/{collection}` in Firestore.
abstract class RemoteStore {
  /// Records the device as active (best effort).
  Future<void> touch(String uid);

  /// Documents written after [sinceUs] (server time), oldest first.
  Future<List<RemoteDoc>> fetch(String uid, String collection, int sinceUs);

  /// Continuous changes after [sinceUs]. Realtime on Android; polling on desktop.
  Stream<List<RemoteDoc>> watch(String uid, String collection, int sinceUs);

  /// Full overwrite of each document, stamping `syncedAt` with the server time.
  Future<void> commit(String uid, List<(String collection, Map<String, dynamic> json)> writes);

  /// Ask polling watchers to check now (after a local push). No-op for realtime stores.
  void poke() {}

  /// Deletes every document in `users/{uid}/{c}` for each of [collections], then `users/{uid}`.
  Future<void> deleteAll(String uid, List<String> collections);
}

/// Picks the Firebase client for this platform: FlutterFire on Android, REST on desktop.
class Backend {
  static late AuthBackend auth;
  static late RemoteStore store;
  static bool _ready = false;

  static bool get usesFlutterFire => !kIsWeb && Platform.isAndroid;

  static Future<void> init() async {
    if (_ready) return;
    // Environment variable on Linux, `--dart-define=TASKMANIA_DEBUG_UID=…` on Android.
    const definedUid = String.fromEnvironment('TASKMANIA_DEBUG_UID');
    final debugUid = definedUid.isNotEmpty ? definedUid : Platform.environment['TASKMANIA_DEBUG_UID'];
    if (kDebugMode && debugUid != null && debugUid.isNotEmpty) {
      // Debug builds only: a signed-in, offline user for testing without an account.
      auth = _DebugAuth(AppUser(uid: debugUid, email: '$debugUid@debug.local', emailVerified: true));
      store = _OfflineStore();
    } else if (usesFlutterFire) {
      await FirebaseBackend.initialize();
      auth = FirebaseAuthBackend();
      store = FirestoreRemoteStore();
    } else {
      final a = await RestAuthBackend.load();
      auth = a;
      store = FirestoreRestStore(a);
    }
    _ready = true;
  }
}

class _DebugAuth implements AuthBackend {
  AppUser? _user;
  final _changes = StreamController<AppUser?>.broadcast();
  _DebugAuth(this._user);

  @override
  AppUser? get currentUser => _user;
  @override
  Stream<AppUser?> userChanges() async* {
    yield _user;
    yield* _changes.stream;
  }

  @override
  Future<void> signIn(String email, String password) async => throw const AuthError('operation-not-allowed');
  @override
  Future<void> register(String email, String password, {String? displayName}) async =>
      throw const AuthError('operation-not-allowed');
  @override
  Future<void> sendEmailVerification() async {}
  @override
  Future<void> sendPasswordReset(String email) async {}
  @override
  Future<AppUser?> reload() async => _user;
  @override
  Future<void> signOut() async {
    _user = null;
    _changes.add(null);
  }

  @override
  Future<void> reauthenticate(String password) async {
    if (password.isEmpty) throw const AuthError('wrong-password');
  }

  @override
  Future<void> deleteAccount() => signOut();
}

class _OfflineStore extends RemoteStore {
  @override
  Future<void> touch(String uid) async {}
  @override
  Future<List<RemoteDoc>> fetch(String uid, String collection, int sinceUs) async => const [];
  @override
  Stream<List<RemoteDoc>> watch(String uid, String collection, int sinceUs) => const Stream.empty();
  @override
  Future<void> commit(String uid, List<(String, Map<String, dynamic>)> writes) async {}
  @override
  Future<void> deleteAll(String uid, List<String> collections) async {}
}
