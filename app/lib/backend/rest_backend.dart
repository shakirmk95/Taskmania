import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../firebase_options.dart';
import 'backend.dart';
import 'firestore_codec.dart';

/// Firebase Auth over its REST API (Identity Toolkit + Secure Token), used on Linux where
/// FlutterFire is not available. The refresh token is kept in a 0600 file in the app data dir.
class RestAuthBackend implements AuthBackend {
  static const _idt = 'https://identitytoolkit.googleapis.com/v1';
  static const _sts = 'https://securetoken.googleapis.com/v1/token';
  final http.Client _http = http.Client();
  final File _file;
  final _changes = StreamController<AppUser?>.broadcast();

  AppUser? _user;
  String? _refreshToken;
  String? _idToken;
  DateTime _idExpiry = DateTime.fromMillisecondsSinceEpoch(0);
  Future<String>? _refreshing;

  RestAuthBackend._(this._file);

  static Future<RestAuthBackend> load() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final a = RestAuthBackend._(File(p.join(dir.path, 'auth.json')));
    try {
      if (await a._file.exists()) {
        final j = jsonDecode(await a._file.readAsString()) as Map<String, dynamic>;
        a._refreshToken = j['refreshToken'] as String?;
        a._user = AppUser(
          uid: j['uid'] as String,
          email: j['email'] as String?,
          displayName: j['displayName'] as String?,
          emailVerified: j['emailVerified'] == true,
        );
      }
    } catch (e) {
      debugPrint('auth state unreadable: $e');
    }
    return a;
  }

  Future<void> _persist() async {
    final u = _user;
    if (u == null || _refreshToken == null) {
      if (await _file.exists()) await _file.delete();
      return;
    }
    await _file.writeAsString(jsonEncode({
      'uid': u.uid,
      'email': u.email,
      'displayName': u.displayName,
      'emailVerified': u.emailVerified,
      'refreshToken': _refreshToken,
    }));
    if (Platform.isLinux || Platform.isMacOS) {
      await Process.run('chmod', ['600', _file.path]);
    }
  }

  void _emit() => _changes.add(_user);

  static AuthError _error(String raw) {
    // e.g. "INVALID_LOGIN_CREDENTIALS" or "WEAK_PASSWORD : Password should be at least 6 characters"
    final code = raw.split(' ').first;
    return switch (code) {
      'EMAIL_NOT_FOUND' || 'INVALID_PASSWORD' || 'INVALID_LOGIN_CREDENTIALS' => const AuthError('invalid-credential'),
      'EMAIL_EXISTS' => const AuthError('email-already-in-use'),
      'WEAK_PASSWORD' => const AuthError('weak-password'),
      'INVALID_EMAIL' || 'MISSING_EMAIL' => const AuthError('invalid-email'),
      'USER_DISABLED' => const AuthError('user-disabled'),
      'TOO_MANY_ATTEMPTS_TRY_LATER' => const AuthError('too-many-requests'),
      'OPERATION_NOT_ALLOWED' || 'PASSWORD_LOGIN_DISABLED' => const AuthError('operation-not-allowed'),
      'TOKEN_EXPIRED' || 'USER_NOT_FOUND' || 'INVALID_REFRESH_TOKEN' || 'INVALID_ID_TOKEN' =>
        const AuthError('user-token-expired', 'Your session expired. Please sign in again.'),
      _ => AuthError('unknown', raw),
    };
  }

  Future<Map<String, dynamic>> _post(String url, Map<String, dynamic> body, {bool form = false}) async {
    final http.Response r;
    try {
      r = form
          ? await _http
              .post(Uri.parse(url), body: body.map((k, v) => MapEntry(k, '$v')))
              .timeout(const Duration(seconds: 30))
          : await _http
              .post(Uri.parse(url), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
              .timeout(const Duration(seconds: 30));
    } on SocketException {
      throw const AuthError('network-request-failed');
    } on TimeoutException {
      throw const AuthError('network-request-failed');
    } on http.ClientException {
      throw const AuthError('network-request-failed');
    }
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      final err = j['error'];
      throw _error(err is Map ? '${err['message']}' : '$err');
    }
    return j;
  }

  String _idtUrl(String method) => '$_idt/accounts:$method?key=${FirebaseConfig.apiKey}';

  void _takeTokens(Map<String, dynamic> j) {
    _idToken = (j['idToken'] ?? j['id_token']) as String?;
    _refreshToken = (j['refreshToken'] ?? j['refresh_token']) as String? ?? _refreshToken;
    final secs = int.tryParse('${j['expiresIn'] ?? j['expires_in'] ?? 3600}') ?? 3600;
    _idExpiry = DateTime.now().add(Duration(seconds: secs - 120));
  }

  Future<AppUser> _lookup() async {
    final j = await _post(_idtUrl('lookup'), {'idToken': _idToken});
    final u = (j['users'] as List).first as Map<String, dynamic>;
    return AppUser(
      uid: u['localId'] as String,
      email: u['email'] as String?,
      displayName: u['displayName'] as String?,
      emailVerified: u['emailVerified'] == true,
    );
  }

  /// A valid ID token for Firestore requests, refreshed when close to expiry.
  Future<String> idToken({bool force = false}) {
    if (!force && _idToken != null && DateTime.now().isBefore(_idExpiry)) return Future.value(_idToken!);
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<String> _refresh() async {
    final rt = _refreshToken;
    if (rt == null) throw const AuthError('user-token-expired', 'Not signed in');
    try {
      _takeTokens(await _post('$_sts?key=${FirebaseConfig.apiKey}', {
        'grant_type': 'refresh_token',
        'refresh_token': rt,
      }, form: true));
    } on AuthError catch (e) {
      if (e.code == 'user-token-expired' || e.code == 'user-disabled') {
        // account gone or revoked: sign out locally
        await signOut();
      }
      rethrow;
    }
    return _idToken!;
  }

  @override
  AppUser? get currentUser => _user;

  @override
  Stream<AppUser?> userChanges() async* {
    yield _user;
    yield* _changes.stream;
  }

  @override
  Future<void> signIn(String email, String password) async {
    _takeTokens(await _post(_idtUrl('signInWithPassword'),
        {'email': email, 'password': password, 'returnSecureToken': true}));
    _user = await _lookup();
    await _persist();
    _emit();
  }

  @override
  Future<void> register(String email, String password, {String? displayName}) async {
    _takeTokens(await _post(_idtUrl('signUp'), {'email': email, 'password': password, 'returnSecureToken': true}));
    if (displayName != null && displayName.isNotEmpty) {
      _takeTokens(await _post(
          _idtUrl('update'), {'idToken': _idToken, 'displayName': displayName, 'returnSecureToken': true}));
    }
    await _post(_idtUrl('sendOobCode'), {'requestType': 'VERIFY_EMAIL', 'idToken': _idToken});
    _user = await _lookup();
    await _persist();
    _emit();
  }

  @override
  Future<void> sendEmailVerification() async {
    final t = await idToken();
    await _post(_idtUrl('sendOobCode'), {'requestType': 'VERIFY_EMAIL', 'idToken': t});
  }

  @override
  Future<void> sendPasswordReset(String email) =>
      _post(_idtUrl('sendOobCode'), {'requestType': 'PASSWORD_RESET', 'email': email});

  @override
  Future<AppUser?> reload() async {
    if (_refreshToken == null) return null;
    // A fresh token carries the current email_verified claim for Firestore rules.
    await idToken(force: true);
    final u = await _lookup();
    if (u != _user) {
      _user = u;
      await _persist();
      _emit();
    }
    return _user;
  }

  @override
  Future<void> signOut() async {
    _user = null;
    _refreshToken = null;
    _idToken = null;
    await _persist();
    _emit();
  }

  @override
  Future<void> reauthenticate(String password) async {
    final email = _user?.email;
    if (email == null) throw const AuthError('user-not-found');
    _takeTokens(await _post(_idtUrl('signInWithPassword'),
        {'email': email, 'password': password, 'returnSecureToken': true}));
    await _persist();
  }

  @override
  Future<void> deleteAccount() async {
    await _post(_idtUrl('delete'), {'idToken': await idToken()});
    await signOut();
  }
}

/// Firestore over REST. "Realtime" is a poll every [pollEvery] (and right after local pushes).
class FirestoreRestStore extends RemoteStore {
  final RestAuthBackend auth;
  final http.Client _http = http.Client();
  final Duration pollEvery;
  final _pokes = StreamController<void>.broadcast();

  FirestoreRestStore(this.auth, {this.pollEvery = const Duration(seconds: 20)});

  static const _root = 'https://firestore.googleapis.com/v1';
  static String get _db => 'projects/${FirebaseConfig.projectId}/databases/(default)';
  static String _docName(String uid, String c, String id) => '$_db/documents/users/$uid/$c/$id';

  Future<dynamic> _post(String url, Object body) async {
    var token = await auth.idToken();
    for (var attempt = 0; attempt < 2; attempt++) {
      final r = await _http
          .post(Uri.parse(url),
              headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 45));
      if (r.statusCode == 401 && attempt == 0) {
        token = await auth.idToken(force: true);
        continue;
      }
      if (r.statusCode != 200) throw HttpException('Firestore ${r.statusCode}: ${r.body}');
      return jsonDecode(r.body);
    }
  }

  @override
  Future<void> touch(String uid) async {
    try {
      await _post('$_root/$_db/documents:commit', {
        'writes': [
          {
            'update': {'name': '$_db/documents/users/$uid', 'fields': {}},
            'updateMask': {'fieldPaths': []},
            'updateTransforms': [
              {'fieldPath': 'lastSeenAt', 'setToServerValue': 'REQUEST_TIME'},
            ],
          },
        ],
      });
    } catch (e) {
      debugPrint('touch failed: $e');
    }
  }

  @override
  Future<List<RemoteDoc>> fetch(String uid, String collection, int sinceUs) async {
    final out = <RemoteDoc>[];
    var cursor = sinceUs;
    const page = 300;
    while (true) {
      final res = await _post('$_root/$_db/documents/users/$uid:runQuery', {
        'structuredQuery': {
          'from': [
            {'collectionId': collection},
          ],
          'where': {
            'fieldFilter': {
              'field': {'fieldPath': 'syncedAt'},
              'op': 'GREATER_THAN',
              'value': {'timestampValue': FirestoreCodec.usToTimestamp(cursor)},
            },
          },
          'orderBy': [
            {'field': {'fieldPath': 'syncedAt'}, 'direction': 'ASCENDING'},
          ],
          'limit': page,
        },
      }) as List;
      var n = 0;
      for (final row in res) {
        final doc = (row as Map)['document'] as Map?;
        if (doc == null) continue;
        n++;
        final data = FirestoreCodec.decodeFields(Map<String, dynamic>.from(doc['fields'] as Map? ?? const {}));
        final synced = data.remove('syncedAt');
        final id = (doc['name'] as String).split('/').last;
        data['id'] ??= id;
        final us = synced is int ? synced : 0;
        if (us > cursor) cursor = us;
        out.add(RemoteDoc(id, data, us));
      }
      if (n < page) break;
    }
    return out;
  }

  @override
  Stream<List<RemoteDoc>> watch(String uid, String collection, int sinceUs) {
    late StreamController<List<RemoteDoc>> ctrl;
    Timer? timer;
    StreamSubscription<void>? pokeSub;
    var cursor = sinceUs;
    var busy = false;

    Future<void> tick() async {
      if (busy || ctrl.isClosed) return;
      busy = true;
      try {
        final docs = await fetch(uid, collection, cursor);
        for (final d in docs) {
          if (d.syncedAtUs > cursor) cursor = d.syncedAtUs;
        }
        if (!ctrl.isClosed) ctrl.add(docs);
      } catch (e) {
        if (!ctrl.isClosed) ctrl.addError(e);
      } finally {
        busy = false;
      }
    }

    ctrl = StreamController<List<RemoteDoc>>(
      onListen: () {
        tick();
        timer = Timer.periodic(pollEvery, (_) => tick());
        pokeSub = _pokes.stream.listen((_) => tick());
      },
      onCancel: () async {
        timer?.cancel();
        await pokeSub?.cancel();
      },
    );
    return ctrl.stream;
  }

  @override
  void poke() => _pokes.add(null);

  @override
  Future<void> deleteAll(String uid, List<String> collections) async {
    final names = <String>[];
    for (final c in collections) {
      String? pageToken;
      do {
        final url = Uri.parse('$_root/$_db/documents/users/$uid/$c').replace(queryParameters: {
          'pageSize': '300',
          'mask.fieldPaths': 'updatedAt',
          'pageToken': ?pageToken,
        });
        final r = await _http
            .get(url, headers: {'Authorization': 'Bearer ${await auth.idToken()}'})
            .timeout(const Duration(seconds: 45));
        if (r.statusCode != 200) throw HttpException('Firestore ${r.statusCode}: ${r.body}');
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        for (final d in (j['documents'] as List?) ?? const []) {
          names.add((d as Map)['name'] as String);
        }
        pageToken = j['nextPageToken'] as String?;
      } while (pageToken != null);
    }
    // Names come back as full resource paths; the user document goes last.
    names.add('$_db/documents/users/$uid');
    for (var i = 0; i < names.length; i += 400) {
      await _post('$_root/$_db/documents:commit', {
        'writes': [
          for (final n in names.skip(i).take(400)) {'delete': n},
        ],
      });
    }
  }

  @override
  Future<void> commit(String uid, List<(String, Map<String, dynamic>)> writes) async {
    for (var i = 0; i < writes.length; i += 400) {
      await _post('$_root/$_db/documents:commit', {
        'writes': [
          for (final (c, json) in writes.skip(i).take(400))
            {
              'update': {
                'name': _docName(uid, c, json['id'] as String),
                'fields': FirestoreCodec.encodeFields(json),
              },
              'updateTransforms': [
                {'fieldPath': 'syncedAt', 'setToServerValue': 'REQUEST_TIME'},
              ],
            },
        ],
      });
    }
  }
}
