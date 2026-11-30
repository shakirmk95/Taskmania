import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../firebase_options.dart';
import 'backend.dart';

class FirebaseBackend {
  static Future<void> initialize() async {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: FirebaseConfig.android);
  }
}

AppUser? _map(User? u) => u == null
    ? null
    : AppUser(uid: u.uid, email: u.email, displayName: u.displayName, emailVerified: u.emailVerified);

Future<T> _wrap<T>(Future<T> f) async {
  try {
    return await f;
  } on FirebaseAuthException catch (e) {
    throw AuthError(e.code, e.message);
  }
}

class FirebaseAuthBackend implements AuthBackend {
  final _auth = FirebaseAuth.instance;

  @override
  AppUser? get currentUser => _map(_auth.currentUser);

  @override
  Stream<AppUser?> userChanges() => _auth.userChanges().map(_map);

  @override
  Future<void> signIn(String email, String password) =>
      _wrap(_auth.signInWithEmailAndPassword(email: email, password: password));

  @override
  Future<void> register(String email, String password, {String? displayName}) => _wrap(() async {
        final cred = await _auth.createUserWithEmailAndPassword(email: email, password: password);
        if (displayName != null && displayName.isNotEmpty) await cred.user?.updateDisplayName(displayName);
        await cred.user?.sendEmailVerification();
      }());

  @override
  Future<void> sendEmailVerification() async => _wrap(_auth.currentUser?.sendEmailVerification() ?? Future.value());

  @override
  Future<void> sendPasswordReset(String email) => _wrap(_auth.sendPasswordResetEmail(email: email));

  @override
  Future<AppUser?> reload() => _wrap(() async {
        await _auth.currentUser?.reload();
        final u = _auth.currentUser;
        // refresh the token so Firestore rules see email_verified
        if (u != null && u.emailVerified) await u.getIdToken(true);
        return _map(u);
      }());

  @override
  Future<void> signOut() => _auth.signOut();

  @override
  Future<void> reauthenticate(String password) => _wrap(() async {
        final u = _auth.currentUser;
        if (u == null || u.email == null) throw const AuthError('user-not-found');
        await u.reauthenticateWithCredential(EmailAuthProvider.credential(email: u.email!, password: password));
      }());

  @override
  Future<void> deleteAccount() => _wrap(_auth.currentUser?.delete() ?? Future.value());
}

class FirestoreRemoteStore extends RemoteStore {
  final _fs = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _col(String uid, String c) =>
      _fs.collection('users').doc(uid).collection(c);

  static int _us(Timestamp t) => t.seconds * 1000000 + t.nanoseconds ~/ 1000;
  static Timestamp _ts(int us) => Timestamp(us ~/ 1000000, (us % 1000000) * 1000);

  static RemoteDoc _doc(DocumentSnapshot<Map<String, dynamic>> d) {
    final data = Map<String, dynamic>.from(d.data() ?? const {});
    final synced = data.remove('syncedAt');
    data['id'] ??= d.id;
    return RemoteDoc(d.id, data, synced is Timestamp ? _us(synced) : 0);
  }

  @override
  Future<void> touch(String uid) => _fs
      .collection('users')
      .doc(uid)
      .set({'lastSeenAt': FieldValue.serverTimestamp()}, SetOptions(merge: true))
      .catchError((_) {});

  @override
  Future<List<RemoteDoc>> fetch(String uid, String collection, int sinceUs) async {
    final snap = await _col(uid, collection)
        .where('syncedAt', isGreaterThan: _ts(sinceUs))
        .get()
        .timeout(const Duration(seconds: 60));
    return snap.docs.map(_doc).toList();
  }

  @override
  Stream<List<RemoteDoc>> watch(String uid, String collection, int sinceUs) => _col(uid, collection)
      .where('syncedAt', isGreaterThan: _ts(sinceUs))
      .snapshots()
      .map((s) => [
            for (final ch in s.docChanges)
              if (ch.type != DocumentChangeType.removed) _doc(ch.doc),
          ]);

  @override
  Future<void> commit(String uid, List<(String, Map<String, dynamic>)> writes) async {
    for (var i = 0; i < writes.length; i += 400) {
      final batch = _fs.batch();
      for (final (c, json) in writes.skip(i).take(400)) {
        batch.set(_col(uid, c).doc(json['id'] as String), {...json, 'syncedAt': FieldValue.serverTimestamp()});
      }
      await batch.commit().timeout(const Duration(seconds: 30));
    }
  }

  @override
  Future<void> deleteAll(String uid, List<String> collections) async {
    for (final c in collections) {
      final snap = await _col(uid, c).get().timeout(const Duration(seconds: 60));
      for (var i = 0; i < snap.docs.length; i += 400) {
        final batch = _fs.batch();
        for (final d in snap.docs.skip(i).take(400)) {
          batch.delete(d.reference);
        }
        await batch.commit().timeout(const Duration(seconds: 30));
      }
    }
    await _fs.collection('users').doc(uid).delete().timeout(const Duration(seconds: 30));
  }
}
