import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../domain/models.dart';
import 'repository.dart';

enum SyncState { idle, syncing, offline, error }

/// Two-way sync between the local store and `users/{uid}/{collection}` in Firestore.
///
/// * Push: dirty local rows are written in batches with a server timestamp `syncedAt`.
/// * Pull: a snapshot listener per collection on `syncedAt > lastPull`. Using the server clock
///   for the pull cursor avoids missing changes from devices whose clocks are skewed.
/// * Conflicts: last-write-wins on the client `updatedAt` (see [Repository.applyRemote]).
class SyncEngine {
  final FirebaseFirestore fs;
  final Repository repo;
  final ValueNotifier<SyncState> state = ValueNotifier(SyncState.idle);
  final ValueNotifier<String?> lastError = ValueNotifier(null);

  final List<StreamSubscription> _subs = [];
  Timer? _debounce;
  Timer? _retry;
  bool _pushing = false;
  bool _again = false;
  bool _stopped = false;

  SyncEngine(this.fs, this.repo);

  String get uid => repo.uid;
  CollectionReference<Map<String, dynamic>> _col(String c) =>
      fs.collection('users').doc(uid).collection(c);

  Future<void> start() async {
    _stopped = false;
    await fs.collection('users').doc(uid).set(
      {'lastSeenAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    ).catchError((_) {});
    for (final c in Collections.all) {
      final last = int.tryParse(await repo.store.meta('pull_$c') ?? '') ?? 0;
      _listen(c, last);
    }
    schedulePush(immediate: true);
    // Remove tombstones older than 30 days (already synced).
    await repo.store.purgeTombstones(nowMs() - const Duration(days: 30).inMilliseconds);
  }

  void _listen(String c, int lastPullMs) {
    var cursor = lastPullMs;
    final q = _col(c).where('syncedAt', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(lastPullMs));
    _subs.add(q.snapshots().listen((snap) async {
      for (final ch in snap.docChanges) {
        if (ch.type == DocumentChangeType.removed) continue;
        final data = Map<String, dynamic>.from(ch.doc.data() ?? const {});
        final synced = data.remove('syncedAt');
        data['id'] ??= ch.doc.id;
        if (synced is Timestamp && synced.millisecondsSinceEpoch > cursor) {
          cursor = synced.millisecondsSinceEpoch;
        }
        await repo.applyRemote(c, data);
      }
      await repo.store.setMeta('pull_$c', '$cursor');
      if (state.value == SyncState.error || state.value == SyncState.offline) {
        state.value = SyncState.idle;
      }
    }, onError: (Object e) {
      lastError.value = '$e';
      state.value = SyncState.error;
      debugPrint('sync listen $c failed: $e');
    }));
  }

  /// One-shot sync without listeners (used by the background worker): push dirty rows, then
  /// pull everything changed on the server since the last cursor.
  Future<void> syncOnce() async {
    _stopped = false;
    await _push();
    for (final c in Collections.all) {
      var cursor = int.tryParse(await repo.store.meta('pull_$c') ?? '') ?? 0;
      final snap = await _col(c)
          .where('syncedAt', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(cursor))
          .get()
          .timeout(const Duration(seconds: 60));
      for (final doc in snap.docs) {
        final data = Map<String, dynamic>.from(doc.data());
        final synced = data.remove('syncedAt');
        data['id'] ??= doc.id;
        if (synced is Timestamp && synced.millisecondsSinceEpoch > cursor) {
          cursor = synced.millisecondsSinceEpoch;
        }
        await repo.applyRemote(c, data);
      }
      await repo.store.setMeta('pull_$c', '$cursor');
    }
    _stopped = true;
  }

  void schedulePush({bool immediate = false}) {
    if (_stopped) return;
    _debounce?.cancel();
    _debounce = Timer(immediate ? Duration.zero : const Duration(seconds: 2), _push);
  }

  Future<void> _push() async {
    if (_pushing) {
      _again = true;
      return;
    }
    _pushing = true;
    try {
      while (!_stopped) {
        final rows = await repo.store.dirty();
        if (rows.isEmpty) break;
        state.value = SyncState.syncing;
        final batch = fs.batch();
        for (final (c, json) in rows) {
          batch.set(_col(c).doc(json['id'] as String), {
            ...json,
            'syncedAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit().timeout(const Duration(seconds: 30));
        for (final (c, json) in rows) {
          await repo.store.markClean(c, json['id'] as String, (json['updatedAt'] as num).toInt());
        }
      }
      state.value = SyncState.idle;
      lastError.value = null;
    } on TimeoutException {
      state.value = SyncState.offline;
      _retryLater();
    } catch (e) {
      lastError.value = '$e';
      state.value = SyncState.error;
      debugPrint('sync push failed: $e');
      _retryLater();
    } finally {
      _pushing = false;
      if (_again) {
        _again = false;
        schedulePush();
      }
    }
  }

  void _retryLater() {
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 30), () => schedulePush(immediate: true));
  }

  Future<void> stop() async {
    _stopped = true;
    _debounce?.cancel();
    _retry?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}
