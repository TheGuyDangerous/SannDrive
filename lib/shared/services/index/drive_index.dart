import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

import '../../models/drive_item.dart';
import '../../models/file_category.dart';

class CategoryUsage {
  final int files;
  final int bytes;
  const CategoryUsage(this.files, this.bytes);
}

class StorageStats {
  final int files;
  final int bytes;
  final Map<FileCategory, CategoryUsage> byCategory;

  const StorageStats({
    this.files = 0,
    this.bytes = 0,
    this.byCategory = const {},
  });

  CategoryUsage of(FileCategory c) =>
      byCategory[c] ?? const CategoryUsage(0, 0);
}

/// The local SQLite copy of the drive: one row per Saved Messages file and
/// per folder. It is a cache of Telegram (rebuilt by a full sync), except
/// for empty folders the user created on this device ([DriveItem.pinned]).
class DriveIndex {
  DriveIndex({sqflite.DatabaseFactory? factory, String? dbPath})
      : _factory = factory,
        _dbPath = dbPath;

  // v2 dropped the cache of v1, which mixed in the demo mode's samples.
  // v3 adds captions, tags, downloads and user-created folders; the cache
  // is rebuilt from Telegram.
  static const _version = 3;

  final sqflite.DatabaseFactory? _factory;
  final String? _dbPath;
  Future<sqflite.Database>? _opening;

  Future<sqflite.Database> get _db => _opening ??= _open();

  static Future<void> _create(sqflite.DatabaseExecutor db) async {
    await db.execute('''
CREATE TABLE items(
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  is_folder INTEGER NOT NULL DEFAULT 0,
  parent_id TEXT,
  size_bytes INTEGER NOT NULL DEFAULT 0,
  modified_ms INTEGER NOT NULL,
  ext TEXT NOT NULL DEFAULT '',
  tg_message_id INTEGER,
  caption TEXT,
  tags TEXT NOT NULL DEFAULT '',
  local_path TEXT,
  pinned INTEGER NOT NULL DEFAULT 0
)''');
    await db.execute('CREATE INDEX idx_items_parent ON items(parent_id)');
    await db.execute('CREATE INDEX idx_items_message ON items(tg_message_id)');
  }

  Future<sqflite.Database> _open() async {
    final factory = _factory ?? sqflite.databaseFactory;
    var path = _dbPath;
    // The browser has no app directory; sqflite's web factory keeps the
    // database in IndexedDB under this name.
    if (path == null && kIsWeb) path = 'drive_index.db';
    if (path == null) {
      final dir = await getApplicationSupportDirectory();
      path = p.join(dir.path, 'drive_index.db');
    }
    return factory.openDatabase(
      path,
      options: sqflite.OpenDatabaseOptions(
        version: _version,
        onCreate: (db, version) => _create(db),
        onUpgrade: (db, from, to) async {
          await db.execute('DROP TABLE IF EXISTS items');
          await _create(db);
        },
      ),
    );
  }

  // Tags are stored space-separated with a space on each side, so a whole
  // tag matches with LIKE '% tag %'.
  static String _tagColumn(List<String> tags) =>
      tags.isEmpty ? '' : ' ${tags.join(' ')} ';

  Map<String, Object?> _toRow(DriveItem item) => {
        'id': item.id,
        'name': item.name,
        'is_folder': item.isFolder ? 1 : 0,
        'parent_id': item.parentId,
        'size_bytes': item.size,
        'modified_ms': item.modified.millisecondsSinceEpoch,
        'ext': item.ext,
        'tg_message_id': item.tgMessageId,
        'caption': item.caption,
        'tags': _tagColumn(item.tags),
        'local_path': item.localPath,
        'pinned': item.pinned ? 1 : 0,
      };

  DriveItem _fromRow(Map<String, Object?> row) => DriveItem(
        id: row['id']! as String,
        name: row['name']! as String,
        isFolder: (row['is_folder']! as int) != 0,
        parentId: row['parent_id'] as String?,
        size: row['size_bytes']! as int,
        modified:
            DateTime.fromMillisecondsSinceEpoch(row['modified_ms']! as int),
        ext: row['ext']! as String,
        tgMessageId: row['tg_message_id'] as int?,
        caption: row['caption'] as String?,
        tags: [
          for (final t in (row['tags'] as String? ?? '').split(' '))
            if (t.isNotEmpty) t
        ],
        localPath: row['local_path'] as String?,
        pinned: (row['pinned'] as int? ?? 0) != 0,
      );

  List<DriveItem> _rows(List<Map<String, Object?>> rows) =>
      [for (final r in rows) _fromRow(r)];

  /// Inserts or replaces one item as is.
  Future<void> insert(DriveItem item) async {
    final db = await _db;
    await db.insert('items', _toRow(item),
        conflictAlgorithm: sqflite.ConflictAlgorithm.replace);
  }

  // Keeps a downloaded copy known across re-syncs of the same message.
  Future<void> _putFiles(
      sqflite.DatabaseExecutor db, Iterable<DriveItem> files) async {
    final ids = [for (final f in files) f.id];
    final known = <String, String>{};
    for (var i = 0; i < ids.length; i += 500) {
      final chunk = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
      final rows = await db.query('items',
          columns: ['id', 'local_path'],
          where:
              'id IN (${List.filled(chunk.length, '?').join(',')}) AND local_path IS NOT NULL',
          whereArgs: chunk);
      for (final r in rows) {
        known[r['id']! as String] = r['local_path']! as String;
      }
    }
    final batch = db.batch();
    for (final f in files) {
      final kept = f.localPath ?? known[f.id];
      batch.insert(
          'items', _toRow(kept == null ? f : f.copyWith(localPath: kept)),
          conflictAlgorithm: sqflite.ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// Makes sure every folder above a file or a pinned folder exists, and
  /// removes derived folders nothing points into any more.
  Future<void> _settleFolders(sqflite.DatabaseExecutor db) async {
    final parents = await db.rawQuery(
        'SELECT DISTINCT parent_id FROM items WHERE parent_id IS NOT NULL');
    final pinned = await db.query('items',
        columns: ['id'], where: 'is_folder = 1 AND pinned = 1');
    final needed = <String>{};
    for (final id in [
      for (final r in parents) r['parent_id']! as String,
      for (final r in pinned) r['id']! as String,
    ]) {
      final path = folderPathOf(id);
      for (var n = 1; n <= path.length; n++) {
        needed.add(folderIdOf(path.sublist(0, n))!);
      }
    }
    final existing = {
      for (final r in await db.query('items',
          columns: ['id', 'pinned'], where: 'is_folder = 1'))
        r['id']! as String: (r['pinned'] as int? ?? 0) != 0,
    };
    final batch = db.batch();
    for (final id in needed) {
      if (existing.containsKey(id)) continue;
      final path = folderPathOf(id);
      batch.insert('items', {
        'id': id,
        'name': path.last,
        'is_folder': 1,
        'parent_id': folderIdOf(path.sublist(0, path.length - 1)),
        'size_bytes': 0,
        'modified_ms': DateTime.now().millisecondsSinceEpoch,
        'ext': '',
        'tags': '',
        'pinned': 0,
      });
    }
    for (final entry in existing.entries) {
      if (!entry.value && !needed.contains(entry.key)) {
        batch.delete('items', where: 'id = ?', whereArgs: [entry.key]);
      }
    }
    await batch.commit(noResult: true);
  }

  /// Adds or updates files (e.g. a finished upload, an edited caption).
  Future<void> upsertFiles(Iterable<DriveItem> files) async {
    final db = await _db;
    await db.transaction((txn) async {
      await _putFiles(txn, files);
      await _settleFolders(txn);
    });
  }

  /// Full sync: the index's files become exactly [files].
  Future<void> replaceFiles(Iterable<DriveItem> files) async {
    final db = await _db;
    final list = files.toList();
    await db.transaction((txn) async {
      final keep = {for (final f in list) f.id};
      final current =
          await txn.query('items', columns: ['id'], where: 'is_folder = 0');
      final batch = txn.batch();
      for (final r in current) {
        final id = r['id']! as String;
        if (!keep.contains(id)) {
          batch.delete('items', where: 'id = ?', whereArgs: [id]);
        }
      }
      await batch.commit(noResult: true);
      await _putFiles(txn, list);
      await _settleFolders(txn);
    });
  }

  /// Forgets files whose messages were deleted.
  Future<void> removeMessages(Iterable<int> messageIds) async {
    final ids = messageIds.toList();
    if (ids.isEmpty) return;
    final db = await _db;
    await db.transaction((txn) async {
      for (var i = 0; i < ids.length; i += 500) {
        final chunk =
            ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
        await txn.delete('items',
            where:
                'tg_message_id IN (${List.filled(chunk.length, '?').join(',')})',
            whereArgs: chunk);
      }
      await _settleFolders(txn);
    });
  }

  String _subtreeWhere(String column) =>
      '($column = ? OR $column LIKE ? ESCAPE \'\\\')';

  List<Object?> _subtreeArgs(String folderId) {
    final escaped = folderId
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    return [folderId, '$escaped/%'];
  }

  /// Removes an item; for a folder, everything inside it too.
  Future<void> delete(String id) async {
    final db = await _db;
    await db.transaction((txn) async {
      if (isFolderId(id)) {
        await txn.delete('items',
            where: '${_subtreeWhere('id')} OR ${_subtreeWhere('parent_id')}',
            whereArgs: [..._subtreeArgs(id), ..._subtreeArgs(id)]);
      } else {
        await txn.delete('items', where: 'id = ?', whereArgs: [id]);
      }
      await _settleFolders(txn);
    });
  }

  /// Creates an (empty) folder on this device.
  Future<void> createFolder(List<String> path) async {
    if (path.isEmpty) return;
    final db = await _db;
    await db.transaction((txn) async {
      await txn.insert(
        'items',
        {
          'id': folderIdOf(path),
          'name': path.last,
          'is_folder': 1,
          'parent_id': folderIdOf(path.sublist(0, path.length - 1)),
          'size_bytes': 0,
          'modified_ms': DateTime.now().millisecondsSinceEpoch,
          'ext': '',
          'tags': '',
          'pinned': 1,
        },
        conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
      );
      await _settleFolders(txn);
    });
  }

  /// Moves the pinned folders of [fromId]'s subtree under [toId] (the files
  /// move by their captions, through [upsertFiles]).
  Future<void> movePinnedFolders(String fromId, String toId) async {
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query('items',
          where: 'is_folder = 1 AND pinned = 1 AND ${_subtreeWhere('id')}',
          whereArgs: _subtreeArgs(fromId));
      final from = folderPathOf(fromId);
      final to = folderPathOf(toId);
      for (final r in rows) {
        final path = folderPathOf(r['id']! as String);
        await txn.delete('items', where: 'id = ?', whereArgs: [r['id']]);
        final moved = [...to, ...path.sublist(from.length)];
        await txn.insert(
          'items',
          {
            ...r,
            'id': folderIdOf(moved),
            'name': moved.last,
            'parent_id': folderIdOf(moved.sublist(0, moved.length - 1)),
          },
          conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
        );
      }
      await _settleFolders(txn);
    });
  }

  Future<void> setLocalPath(String id, String? path) async {
    final db = await _db;
    await db.update('items', {'local_path': path},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<DriveItem?> item(String id) async {
    final db = await _db;
    final rows =
        await db.query('items', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  Future<List<DriveItem>> children(String? parentId) async {
    final db = await _db;
    return _rows(await db.query(
      'items',
      where: parentId == null ? 'parent_id IS NULL' : 'parent_id = ?',
      whereArgs: parentId == null ? null : [parentId],
      orderBy: 'is_folder DESC, name COLLATE NOCASE ASC',
    ));
  }

  /// Every file inside [folderId], however deep.
  Future<List<DriveItem>> filesUnder(String folderId) async {
    final db = await _db;
    return _rows(await db.query('items',
        where: 'is_folder = 0 AND ${_subtreeWhere('parent_id')}',
        whereArgs: _subtreeArgs(folderId)));
  }

  /// Every folder, for pickers.
  Future<List<DriveItem>> folders() async {
    final db = await _db;
    return _rows(await db.query('items',
        where: 'is_folder = 1', orderBy: 'id COLLATE NOCASE ASC'));
  }

  /// Matches names, tags and caption text; `#tag` matches that tag only.
  Future<List<DriveItem>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final db = await _db;
    String like(String s) =>
        s.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
    if (q.startsWith('#') && q.length > 1 && !q.contains(' ')) {
      return _rows(await db.query(
        'items',
        where: r"tags LIKE ? ESCAPE '\'",
        whereArgs: ['% ${like(q.substring(1))} %'],
        orderBy: 'name COLLATE NOCASE ASC',
      ));
    }
    final pattern = '%${like(q)}%';
    return _rows(await db.query(
      'items',
      where: r"name LIKE ? ESCAPE '\' OR tags LIKE ? ESCAPE '\' "
          r"OR caption LIKE ? ESCAPE '\'",
      whereArgs: [pattern, pattern, pattern],
      orderBy: 'is_folder DESC, name COLLATE NOCASE ASC',
    ));
  }

  Future<List<DriveItem>> recent({int limit = 50}) async {
    final db = await _db;
    return _rows(await db.query(
      'items',
      where: 'is_folder = 0',
      orderBy: 'modified_ms DESC',
      limit: limit,
    ));
  }

  /// Files of the given categories, newest first (the Photos tab).
  Future<List<DriveItem>> filesOf(Set<FileCategory> categories) async {
    final exts = {
      for (final row in await (await _db)
          .rawQuery('SELECT DISTINCT ext FROM items WHERE is_folder = 0'))
        row['ext'] as String? ?? '',
    }.where((e) => categories.contains(fileCategoryOf(e))).toList();
    if (exts.isEmpty) return const [];
    final db = await _db;
    return _rows(await db.query(
      'items',
      where:
          'is_folder = 0 AND ext IN (${List.filled(exts.length, '?').join(',')})',
      whereArgs: exts,
      orderBy: 'modified_ms DESC',
    ));
  }

  Future<StorageStats> stats() async {
    final db = await _db;
    final rows = await db.rawQuery(
        'SELECT ext, COUNT(*) AS n, COALESCE(SUM(size_bytes), 0) AS bytes '
        'FROM items WHERE is_folder = 0 GROUP BY ext');
    var files = 0;
    var bytes = 0;
    final counts = <FileCategory, int>{};
    final sizes = <FileCategory, int>{};
    for (final row in rows) {
      final category = fileCategoryOf(row['ext'] as String? ?? '');
      final n = (row['n'] as num?)?.toInt() ?? 0;
      final b = (row['bytes'] as num?)?.toInt() ?? 0;
      files += n;
      bytes += b;
      counts[category] = (counts[category] ?? 0) + n;
      sizes[category] = (sizes[category] ?? 0) + b;
    }
    return StorageStats(
      files: files,
      bytes: bytes,
      byCategory: {
        for (final c in counts.keys) c: CategoryUsage(counts[c]!, sizes[c]!),
      },
    );
  }

  /// Forgets everything, e.g. after signing out.
  Future<void> clear() async {
    final db = await _db;
    await db.delete('items');
  }

  Future<void> close() async {
    final opening = _opening;
    if (opening == null) return;
    final db = await opening;
    await db.close();
  }
}
