import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sanndrive/shared/models/drive_item.dart';
import 'package:sanndrive/shared/models/file_category.dart';
import 'package:sanndrive/shared/services/index/drive_index.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late DriveIndex index;

  setUp(() {
    index =
        DriveIndex(factory: databaseFactoryFfi, dbPath: inMemoryDatabasePath);
  });

  tearDown(() => index.close());

  DriveItem file(String id, String name,
          {String? parentId, int size = 10, DateTime? modified}) =>
      DriveItem(
        id: id,
        name: name,
        size: size,
        modified: modified ?? DateTime(2026, 7, 1),
        ext: extOf(name),
        parentId: parentId,
      );

  DriveItem folder(String id, String name, {String? parentId}) => DriveItem(
        id: id,
        name: name,
        isFolder: true,
        modified: DateTime(2026, 7, 1),
        parentId: parentId,
      );

  test('insert and children scope items to their parent, folders first',
      () async {
    await index.insert(folder('f1', 'Docs'));
    await index.insert(file('a', 'zebra.txt'));
    await index.insert(file('b', 'apple.txt'));
    await index.insert(file('c', 'nested.pdf', parentId: 'f1'));

    final root = await index.children(null);
    expect([for (final i in root) i.id], ['f1', 'b', 'a']);

    final inDocs = await index.children('f1');
    expect(inDocs.single.id, 'c');
    expect(inDocs.single.parentId, 'f1');
    expect(inDocs.single.ext, 'pdf');
  });

  test('search matches across the whole index, case-insensitive', () async {
    await index.insert(folder('f1', 'Reports'));
    await index.insert(file('a', 'Quarterly report.pdf'));
    await index.insert(file('b', 'notes.txt', parentId: 'f1'));
    await index.insert(file('c', 'REPORT-final.docx', parentId: 'f1'));

    final hits = await index.search('report');
    expect([for (final i in hits) i.id], containsAll(['f1', 'a', 'c']));
    expect(hits, hasLength(3));
    expect(await index.search('  '), isEmpty);
    expect(await index.search('%'), isEmpty);
  });

  test('rename updates name and recomputes ext for files', () async {
    await index.insert(file('a', 'draft.txt'));
    await index.insert(folder('f1', 'Old'));

    await index.rename('a', 'final.pdf');
    await index.rename('f1', 'New');

    final a = await index.item('a');
    expect(a!.name, 'final.pdf');
    expect(a.ext, 'pdf');
    final f = await index.item('f1');
    expect(f!.name, 'New');
    expect(f.ext, '');
  });

  test('delete removes an item and all of its descendants', () async {
    await index.insert(folder('f1', 'Top'));
    await index.insert(folder('f2', 'Inner', parentId: 'f1'));
    await index.insert(file('a', 'deep.txt', parentId: 'f2'));
    await index.insert(file('b', 'kept.txt'));

    await index.delete('f1');

    expect(await index.item('f1'), isNull);
    expect(await index.item('f2'), isNull);
    expect(await index.item('a'), isNull);
    expect((await index.children(null)).single.id, 'b');
  });

  test('recent lists files only, newest first', () async {
    await index.insert(folder('f1', 'Docs'));
    await index.insert(file('a', 'old.txt', modified: DateTime(2026, 6, 1)));
    await index.insert(file('b', 'new.txt', modified: DateTime(2026, 7, 10)));

    final recent = await index.recent();
    expect([for (final i in recent) i.id], ['b', 'a']);
  });

  test('stats sum files and bytes per category', () async {
    await index.insert(folder('f1', 'Docs'));
    await index.insert(file('a', 'clip.mp4', size: 100));
    await index.insert(file('b', 'song.MP3', size: 20));
    await index.insert(file('c', 'notes.pdf', size: 5, parentId: 'f1'));
    await index.insert(file('d', 'readme.pdf', size: 7));
    await index.insert(file('e', 'blob', size: 1));

    final stats = await index.stats();
    expect(stats.files, 5);
    expect(stats.bytes, 133);
    expect(stats.of(FileCategory.video).bytes, 100);
    expect(stats.of(FileCategory.document).files, 2);
    expect(stats.of(FileCategory.document).bytes, 12);
    expect(stats.of(FileCategory.other).files, 1);
    expect(stats.of(FileCategory.archive).files, 0);
  });

  test('clear forgets every item', () async {
    await index.insert(folder('f1', 'Docs'));
    await index.insert(file('a', 'x.txt', parentId: 'f1'));
    await index.clear();
    expect(await index.children(null), isEmpty);
    expect(await index.item('a'), isNull);
  });

  test('upgrading from v1 drops the old cache (including demo samples)',
      () async {
    final dir = Directory.systemTemp.createTempSync('sanndrive-index');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'drive_index.db');
    final v1 = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('CREATE TABLE items(id TEXT PRIMARY KEY, '
                'name TEXT NOT NULL, is_folder INTEGER NOT NULL DEFAULT 0, '
                'parent_id TEXT, size_bytes INTEGER NOT NULL DEFAULT 0, '
                'modified_ms INTEGER NOT NULL, ext TEXT NOT NULL DEFAULT \'\', '
                'tg_message_id INTEGER, caption_tag TEXT)');
            await db.insert('items', {
              'id': 'r1',
              'name': 'Aurora timelapse.mp4',
              'modified_ms': 0,
            });
          },
        ));
    await v1.close();

    final upgraded = DriveIndex(factory: databaseFactoryFfi, dbPath: path);
    expect(await upgraded.children(null), isEmpty);
    await upgraded.close();
  });
}
