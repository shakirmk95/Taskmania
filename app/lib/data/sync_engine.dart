import 'dart:async';

import 'package:flutter/foundation.dart';

import '../backend/backend.dart';
import '../domain/models.dart';
import 'repository.dart';

enum SyncState { idle, syncing, offline, error }

/// Two-way sync between the local store and `users/{uid}/{collection}` in Firestore.
///
/// * Push: dirty local rows are written in batches with a server timestamp `syncedAt`.
/// * Pull: a watch per collection on `syncedAt > cursor` (realtime listener on Android, polling
///   on desktop). Using the server clock for the cursor avoids missing changes from devices with
///   skewed clocks.
/// * Conflicts: last-write-wins on the client `updatedAt` (see [Repository.applyRemote]).
class SyncEngine {
  final RemoteStore remote;
  final Repository repo;
  final ValueNotifier<SyncState> state = ValueNotifier(SyncState.idle);
  final ValueNotifier<String?> lastError = ValueNotifier(null);

  final List<StreamSubscription> _subs = [];
  Timer? _debounce;
  Timer? _retry;
  bool _pushing = false;
  bool _again = false;
  bool _stopped = false;

  SyncEngine(this.remote, this.repo);

  String get uid => repo.uid;
  bool get isStopped => _stopped;

  /// Pull cursor in microseconds. Older builds stored milliseconds under `pull_<c>`.
  Future<int> _cursor(String c) async {
    final us = int.tryParse(await repo.store.meta('pullus_$c') ?? '');
    if (us != null) return us;
    return (int.tryParse(await repo.store.meta('pull_$c') ?? '') ?? 0) * 1000;
  }

  Future<void> _apply(String c, List<RemoteDoc> docs, int cursor) async {
    for (final d in docs) {
      if (d.syncedAtUs > cursor) cursor = d.syncedAtUs;
      await repo.applyRemote(c, d.data);
    }
    await repo.store.setMeta('pullus_$c', '$cursor');
  }

  Future<void> start() async {
    _stopped = false;
    unawaited(remote.touch(uid));
    for (final c in Collections.all) {
      _listen(c, await _cursor(c));
    }
    schedulePush(immediate: true);
    // Remove tombstones older than 30 days (already synced).
    await repo.store.purgeTombstones(nowMs() - const Duration(days: 30).inMilliseconds);
  }

  void _listen(String c, int since) {
    var cursor = since;
    _subs.add(remote.watch(uid, c, since).listen((docs) async {
      for (final d in docs) {
        if (d.syncedAtUs > cursor) cursor = d.syncedAtUs;
      }
      await _apply(c, docs, cursor);
      if (state.value == SyncState.error || state.value == SyncState.offline) {
        state.value = SyncState.idle;
        lastError.value = null;
      }
    }, onError: (Object e) {
      lastError.value = '$e';
      state.value = SyncState.error;
      debugPrint('sync listen $c failed: $e');
    }));
  }

  /// One-shot sync without listeners (background worker): push dirty rows, then pull
  /// everything changed on the server since the last cursor.
  Future<void> syncOnce() async {
    _stopped = false;
    await _push();
    for (final c in Collections.all) {
      final cursor = await _cursor(c);
      await _apply(c, await remote.fetch(uid, c, cursor), cursor);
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
    var pushed = false;
    try {
      while (!_stopped) {
        final rows = await repo.store.dirty();
        if (rows.isEmpty) break;
        state.value = SyncState.syncing;
        await remote.commit(uid, rows).timeout(const Duration(seconds: 60));
        for (final (c, json) in rows) {
          await repo.store.markClean(c, json['id'] as String, (json['updatedAt'] as num).toInt());
        }
        pushed = true;
      }
      state.value = SyncState.idle;
      lastError.value = null;
      if (pushed) remote.poke();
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
