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

  DriveItem file(int id, String name,
          {List<String> folder = const [],
          int size = 10,
          DateTime? modified,
          List<String> tags = const [],
          String? caption}) =>
      DriveItem(
        id: 'tg-$id',
        name: name,
        size: size,
        modified: modified ?? DateTime(2026, 7, 1),
        ext: extOf(name),
        parentId: folderIdOf(folder),
        tgMessageId: id,
        tags: tags,
        caption: caption,
      );

  test('files create their folders, folders first, sorted by name', () async {
    await index.upsertFiles([
      file(1, 'zebra.txt'),
      file(2, 'apple.txt'),
      file(3, 'nested.pdf', folder: ['Docs', 'Deep']),
    ]);

    final root = await index.children(null);
    expect([for (final i in root) i.id], ['dir:Docs', 'tg-2', 'tg-1']);
    expect(root.first.isFolder, isTrue);
    expect((await index.children('dir:Docs')).single.id, 'dir:Docs/Deep');
    final deep = await index.children('dir:Docs/Deep');
    expect(deep.single.name, 'nested.pdf');
    expect(deep.single.ext, 'pdf');
  });

  test('replaceFiles mirrors Telegram and prunes derived folders', () async {
    await index.upsertFiles([
      file(1, 'a.txt', folder: ['Old']),
      file(2, 'b.txt'),
    ]);
    await index.createFolder(['Mine']);
    await index.replaceFiles([
      file(2, 'b.txt'),
      file(3, 'c.txt', folder: ['New'])
    ]);

    final names = [for (final i in await index.children(null)) i.name];
    expect(names, ['Mine', 'New', 'b.txt']);
    expect((await index.children('dir:New')).single.name, 'c.txt');
    expect(await index.item('tg-1'), isNull);
    expect(await index.item('dir:Old'), isNull);
    expect((await index.item('dir:Mine'))!.pinned, isTrue);
  });

  test('a downloaded copy survives a re-sync of the same message', () async {
    await index.upsertFiles([file(1, 'a.txt')]);
    await index.setLocalPath('tg-1', '/tmp/a.txt');
    await index.replaceFiles([file(1, 'a renamed.txt')]);
    final item = await index.item('tg-1');
    expect(item!.name, 'a renamed.txt');
    expect(item.localPath, '/tmp/a.txt');
  });

  test('removeMessages and delete of a folder subtree', () async {
    await index.upsertFiles([
      file(1, 'a.txt', folder: ['Top']),
      file(2, 'b.txt', folder: ['Top', 'In']),
      file(3, 'c.txt', folder: ['Topper']),
    ]);
    await index.createFolder(['Top', 'Empty']);

    expect([for (final f in await index.filesUnder('dir:Top')) f.id]..sort(),
        ['tg-1', 'tg-2']);
    await index.delete('dir:Top');
    expect(await index.item('dir:Top/Empty'), isNull);
    expect([for (final i in await index.children(null)) i.id], ['dir:Topper']);

    await index.removeMessages([3]);
    expect(await index.children(null), isEmpty);
  });

  test('pinned folders move with their parent', () async {
    await index.createFolder(['A', 'Sub']);
    await index.movePinnedFolders('dir:A', 'dir:B/A');
    expect(await index.item('dir:A'), isNull);
    final moved = await index.item('dir:B/A/Sub');
    expect(moved!.pinned, isTrue);
    expect(moved.parentId, 'dir:B/A');
    expect((await index.item('dir:B'))!.isFolder, isTrue);
  });

  test('search covers names, tags and captions; #tag is exact', () async {
    await index.upsertFiles([
      file(1, 'Quarterly report.pdf'),
      file(2, 'notes.txt', tags: ['report_draft']),
      file(3, 'scan.jpg', caption: 'tax REPORT\n#sanndrive scan.jpg'),
      file(4, 'x.bin', tags: ['tax']),
    ]);
    expect([for (final i in await index.search('report')) i.id]..sort(),
        ['tg-1', 'tg-2', 'tg-3']);
    expect([for (final i in await index.search('#tax')) i.id], ['tg-4']);
    expect(await index.search('#ta'), isEmpty);
    expect(await index.search('  '), isEmpty);
    expect(await index.search('%'), isEmpty);
  });

  test('recent, media and stats', () async {
    await index.upsertFiles([
      file(1, 'old.txt', modified: DateTime(2026, 6, 1), size: 5),
      file(2, 'clip.mp4', modified: DateTime(2026, 7, 10), size: 100),
      file(3, 'pic.JPG',
          modified: DateTime(2026, 7, 5), size: 20, folder: ['Photos']),
      file(4, 'blob', size: 1),
    ]);
    expect([for (final i in await index.recent()) i.id].first, 'tg-2');
    expect([
      for (final i
          in await index.filesOf({FileCategory.image, FileCategory.video}))
        i.id
    ], [
      'tg-2',
      'tg-3'
    ]);

    final stats = await index.stats();
    expect(stats.files, 4);
    expect(stats.bytes, 126);
    expect(stats.of(FileCategory.video).bytes, 100);
    expect(stats.of(FileCategory.image).files, 1);
    expect(stats.of(FileCategory.other).files, 1);
    expect(stats.of(FileCategory.archive).files, 0);
  });

  test('clear forgets every item', () async {
    await index.upsertFiles([
      file(1, 'x.txt', folder: ['Docs'])
    ]);
    await index.clear();
    expect(await index.children(null), isEmpty);
  });

  test('older index versions (with demo samples) are dropped', () async {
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
    await upgraded.upsertFiles([
      file(1, 'a.txt', tags: ['t'])
    ]);
    expect((await upgraded.item('tg-1'))!.tags, ['t']);
    await upgraded.close();
  });
}
