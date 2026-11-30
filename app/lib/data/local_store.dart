import 'dart:convert';

import 'package:path/path.dart' as p;
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show sqfliteFfiInit, databaseFactoryFfi;

/// One SQLite database per signed-in user. Records are stored as JSON documents keyed by
/// (collection, id) together with sync bookkeeping. This is the app's source of truth; Firestore
/// is a replica kept in sync by [SyncEngine].
class LocalStore {
  final Database db;
  LocalStore._(this.db);

  static bool _ffi = false;

  /// Android: the app databases dir. Desktop: sqlite via FFI in the app data dir
  /// (~/.local/share/com.codecompany.taskmania), shared by the main window and sticky windows.
  static Future<String> _dir() async {
    if (Platform.isAndroid) return getDatabasesPath();
    if (!_ffi) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _ffi = true;
    }
    final d = await getApplicationSupportDirectory();
    await d.create(recursive: true);
    return d.path;
  }

  static Future<LocalStore> open(String uid) async {
    final dir = await _dir();
    final db = await openDatabase(
      p.join(dir, 'taskmania_$uid.db'),
      version: 1,
      // Several processes (desktop main window + sticky windows) may share the file.
      onConfigure: (db) async {
        if (!Platform.isAndroid) await db.rawQuery('PRAGMA busy_timeout = 5000');
      },
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE records(
            collection TEXT NOT NULL,
            id TEXT NOT NULL,
            data TEXT NOT NULL,
            updatedAt INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0,
            dirty INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY(collection, id))''');
        await db.execute('CREATE INDEX idx_dirty ON records(dirty)');
        await db.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)');
      },
    );
    return LocalStore._(db);
  }

  Future<List<Map<String, dynamic>>> all(String collection) async {
    final rows = await db.query('records',
        columns: ['data'], where: 'collection = ? AND deleted = 0', whereArgs: [collection]);
    return rows.map((r) => jsonDecode(r['data'] as String) as Map<String, dynamic>).toList();
  }

  Future<Map<String, dynamic>?> get(String collection, String id) async {
    final rows = await db.query('records',
        columns: ['data'], where: 'collection = ? AND id = ?', whereArgs: [collection, id]);
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first['data'] as String) as Map<String, dynamic>;
  }

  Future<int?> updatedAtOf(String collection, String id) async {
    final rows = await db.query('records',
        columns: ['updatedAt'], where: 'collection = ? AND id = ?', whereArgs: [collection, id]);
    return rows.isEmpty ? null : rows.first['updatedAt'] as int;
  }

  /// Local write (marks dirty so it is pushed).
  Future<void> put(String collection, Map<String, dynamic> json, {bool dirty = true}) async {
    await db.insert(
      'records',
      {
        'collection': collection,
        'id': json['id'],
        'data': jsonEncode(json),
        'updatedAt': json['updatedAt'] ?? 0,
        'deleted': (json['deleted'] == true) ? 1 : 0,
        'dirty': dirty ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<(String, Map<String, dynamic>)>> dirty({int limit = 400}) async {
    final rows = await db.query('records',
        columns: ['collection', 'data'], where: 'dirty = 1', limit: limit);
    return rows
        .map((r) =>
            (r['collection'] as String, jsonDecode(r['data'] as String) as Map<String, dynamic>))
        .toList();
  }

  /// Clears the dirty flag only if the record was not modified again meanwhile.
  Future<void> markClean(String collection, String id, int updatedAt) => db.update(
        'records',
        {'dirty': 0},
        where: 'collection = ? AND id = ? AND updatedAt = ?',
        whereArgs: [collection, id, updatedAt],
      );

  Future<void> purgeTombstones(int olderThanMs) => db.delete('records',
      where: 'deleted = 1 AND dirty = 0 AND updatedAt < ?', whereArgs: [olderThanMs]);

  Future<String?> meta(String key) async {
    final rows = await db.query('meta', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setMeta(String key, String value) => db.insert('meta', {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace);

  /// Removes every record and sync cursor (used when the account is deleted).
  Future<void> clearAll() async {
    await db.delete('records');
    await db.delete('meta');
  }

  Future<void> close() => db.close();
}
