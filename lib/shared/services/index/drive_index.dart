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

class DriveIndex {
  DriveIndex({sqflite.DatabaseFactory? factory, String? dbPath})
      : _factory = factory,
        _dbPath = dbPath;

  // v2 drops everything cached by v1, which mixed in the sample data of
  // the old demo mode; the index is rebuilt from Telegram.
  static const _version = 2;

  final sqflite.DatabaseFactory? _factory;
  final String? _dbPath;
  Future<sqflite.Database>? _opening;

  Future<sqflite.Database> get _db => _opening ??= _open();

  Future<sqflite.Database> _open() async {
    final factory = _factory ?? sqflite.databaseFactory;
    var path = _dbPath;
    if (path == null) {
      final dir = await getApplicationSupportDirectory();
      path = p.join(dir.path, 'drive_index.db');
    }
    return factory.openDatabase(
      path,
      options: sqflite.OpenDatabaseOptions(
        version: _version,
        onCreate: (db, version) async {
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
  caption_tag TEXT
)''');
          await db.execute('CREATE INDEX idx_items_parent ON items(parent_id)');
        },
        onUpgrade: (db, from, to) async {
          if (from < 2) await db.delete('items');
        },
      ),
    );
  }

  Map<String, Object?> _toRow(DriveItem item) => {
        'id': item.id,
        'name': item.name,
        'is_folder': item.isFolder ? 1 : 0,
        'parent_id': item.parentId,
        'size_bytes': item.size,
        'modified_ms': item.modified.millisecondsSinceEpoch,
        'ext': item.ext,
        'tg_message_id': item.tgMessageId,
        'caption_tag': item.captionTag,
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
        captionTag: row['caption_tag'] as String?,
      );

  Future<void> insert(DriveItem item) async {
    final db = await _db;
    await db.insert('items', _toRow(item),
        conflictAlgorithm: sqflite.ConflictAlgorithm.replace);
  }

  Future<void> delete(String id) async {
    final db = await _db;
    final ids = <String>[id];
    var frontier = <String>[id];
    while (frontier.isNotEmpty) {
      final marks = List.filled(frontier.length, '?').join(',');
      final rows = await db.query('items',
          columns: ['id'], where: 'parent_id IN ($marks)', whereArgs: frontier);
      frontier = [for (final r in rows) r['id']! as String];
      ids.addAll(frontier);
    }
    final marks = List.filled(ids.length, '?').join(',');
    await db.delete('items', where: 'id IN ($marks)', whereArgs: ids);
  }

  Future<void> rename(String id, String name) async {
    final db = await _db;
    await db.update(
      'items',
      {'name': name, 'ext': extOf(name)},
      where: 'id = ? AND is_folder = 0',
      whereArgs: [id],
    );
    await db.update(
      'items',
      {'name': name},
      where: 'id = ? AND is_folder = 1',
      whereArgs: [id],
    );
  }

  Future<DriveItem?> item(String id) async {
    final db = await _db;
    final rows =
        await db.query('items', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  Future<List<DriveItem>> children(String? parentId) async {
    final db = await _db;
    final rows = await db.query(
      'items',
      where: parentId == null ? 'parent_id IS NULL' : 'parent_id = ?',
      whereArgs: parentId == null ? null : [parentId],
      orderBy: 'is_folder DESC, name COLLATE NOCASE ASC',
    );
    return [for (final r in rows) _fromRow(r)];
  }

  Future<List<DriveItem>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final db = await _db;
    final escaped =
        q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
    final rows = await db.query(
      'items',
      where: r"name LIKE ? ESCAPE '\'",
      whereArgs: ['%$escaped%'],
      orderBy: 'is_folder DESC, name COLLATE NOCASE ASC',
    );
    return [for (final r in rows) _fromRow(r)];
  }

  Future<List<DriveItem>> recent({int limit = 50}) async {
    final db = await _db;
    final rows = await db.query(
      'items',
      where: 'is_folder = 0',
      orderBy: 'modified_ms DESC',
      limit: limit,
    );
    return [for (final r in rows) _fromRow(r)];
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
