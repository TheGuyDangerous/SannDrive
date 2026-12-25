import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/controllers/drive_controller.dart';
import 'package:sanndrive/shared/models/drive_item.dart';
import 'package:sanndrive/shared/services/drive/drive_caption.dart';
import 'package:sanndrive/shared/services/index/drive_index.dart';
import 'package:sanndrive/shared/services/telegram/credentials.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_client.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/fake_tdlib.dart';
import '../../support/wait.dart';

void main() {
  sqfliteFfiInit();

  late FakeTdlib td;
  late TdlibClient client;
  late DriveIndex index;
  late DriveController drive;
  DriveController? started;

  int save(String caption, {String file = 'upload.bin', int size = 10}) =>
      td.addSaved(td.fileMessage(fileName: file, size: size, caption: caption))[
          'id'] as int;

  String captionOf(int id) =>
      (((td.saved[id]!['content'] as Map)['caption'] as Map)['text'] as String);

  Future<void> start() async {
    drive = started = DriveController(index, client, editGap: Duration.zero);
    await client.start();
    await waitUntil(() => drive.state.lastSynced != null);
  }

  DriveItem item(String name) => [
        ...drive.state.items,
        ...drive.state.results,
      ].firstWhere((i) => i.name == name);

  setUp(() {
    td = FakeTdlib(loggedIn: true);
    client = TdlibClient(
      transport: td,
      credentials: const TgCredentials(
          apiId: 1, apiHash: '0123456789abcdef0123456789abcdef'),
      environment: FakeTdlibEnvironment(),
    );
    index =
        DriveIndex(factory: databaseFactoryFfi, dbPath: inMemoryDatabasePath);
  });

  tearDown(() async {
    started?.dispose();
    started = null;
    client.dispose();
    await index.close();
  });

  test('sync rebuilds folders, names and tags from captions', () async {
    save('#sanndrive Budget.xlsx\n📁 Work/2027\n#money', file: 'b.xlsx');
    save('#sanndrive notes.txt', file: 'notes.txt');
    save('From my phone #receipts', file: 'IMG_1.jpg');
    await start();

    expect(drive.state.items.map((i) => i.name),
        ['Work', 'IMG_1.jpg', 'notes.txt']);
    expect(item('IMG_1.jpg').tags, ['receipts']);

    await drive.open('dir:Work');
    expect(drive.state.items.single.name, '2027');
    await drive.open('dir:Work/2027');
    final budget = item('Budget.xlsx');
    expect(budget.tags, ['money']);
    expect(budget.ext, 'xlsx');
    expect(drive.state.stack.map((c) => c.name), ['My Drive', 'Work', '2027']);
  });

  test('a re-sync drops files deleted elsewhere and empty derived folders',
      () async {
    final id = save('#sanndrive a.txt\n📁 Old');
    save('#sanndrive keep.txt');
    await start();
    expect(drive.state.items.map((i) => i.name), ['Old', 'keep.txt']);

    td.saved.remove(id);
    await drive.sync();
    expect(drive.state.items.map((i) => i.name), ['keep.txt']);
  });

  test('live changes from other devices keep the index consistent', () async {
    await start();
    td.externalAdd(
        td.fileMessage(fileName: 'live.pdf', caption: '#sanndrive live.pdf'));
    await waitUntil(() => drive.state.items.any((i) => i.name == 'live.pdf'));

    final id = item('live.pdf').tgMessageId!;
    td.externalCaption(id, '#sanndrive live.pdf\n📁 Inbox');
    await waitUntil(() => drive.state.items.any((i) => i.name == 'Inbox'));
    expect(drive.state.items.map((i) => i.name), ['Inbox']);

    td.externalDelete([id]);
    await waitUntil(() => drive.state.items.isEmpty);
  });

  test('renaming a file edits only the name in its caption', () async {
    final id = save('Keep this note\n#sanndrive old.txt\n📁 Docs\n#tag');
    await start();
    await drive.open('dir:Docs');

    await drive.rename(item('old.txt'), 'new.md');
    final caption = DriveCaption.parse(captionOf(id));
    expect(caption.name, 'new.md');
    expect(caption.folder, ['Docs']);
    expect(caption.tags, ['tag']);
    expect(caption.note, 'Keep this note');
    expect(item('new.md').ext, 'md');
  });

  test('renaming a folder rewrites every file inside it', () async {
    final a = save('#sanndrive a.txt\n📁 Trips');
    final b = save('#sanndrive b.txt\n📁 Trips/Rome');
    final other = save('#sanndrive c.txt\n📁 Tripsy');
    await start();

    await drive.rename(item('Trips'), 'Travel');
    expect(DriveCaption.parse(captionOf(a)).folder, ['Travel']);
    expect(DriveCaption.parse(captionOf(b)).folder, ['Travel', 'Rome']);
    expect(DriveCaption.parse(captionOf(other)).folder, ['Tripsy']);
    expect(drive.state.items.map((i) => i.name), ['Travel', 'Tripsy']);
    expect(td.sent('editMessageCaption'), hasLength(2));
  });

  test('moving files and folders, never into themselves', () async {
    final file = save('#sanndrive a.txt');
    save('#sanndrive b.txt\n📁 Box');
    await start();

    await drive.move([item('a.txt')], 'dir:Box');
    expect(DriveCaption.parse(captionOf(file)).folder, ['Box']);

    await drive.createFolder('Archive');
    await drive.move([item('Box')], 'dir:Archive');
    expect(DriveCaption.parse(captionOf(file)).folder, ['Archive', 'Box']);
    expect(drive.state.items.map((i) => i.name), ['Archive']);

    await expectLater(drive.move([item('Archive')], 'dir:Archive/Box'),
        throwsA(isA<DriveException>()));
  });

  test('tags are written to the caption and searchable', () async {
    final id = save('#sanndrive invoice.pdf');
    save('#sanndrive other.pdf\n#misc');
    await start();

    await drive.setTags(item('invoice.pdf'), ['tax', 'y2027']);
    expect(captionOf(id), '#sanndrive invoice.pdf\n#tax #y2027');

    await drive.setQuery('#tax');
    expect(drive.state.results.map((i) => i.name), ['invoice.pdf']);
    await drive.setQuery('#ta');
    expect(drive.state.results, isEmpty, reason: '#tag matches whole tags');
    await drive.setQuery('y2027');
    expect(drive.state.results.map((i) => i.name), ['invoice.pdf']);
    await drive.setQuery('other');
    expect(drive.state.results.map((i) => i.name), ['other.pdf']);
  });

  test('deleting a folder deletes every message inside it', () async {
    final a = save('#sanndrive a.txt\n📁 Old');
    final b = save('#sanndrive b.txt\n📁 Old/Deep');
    final c = save('#sanndrive c.txt');
    await start();

    await drive.delete([item('Old')]);
    expect(td.saved.keys, [c]);
    expect((td.sent('deleteMessages').single['message_ids'] as List).toSet(),
        {a, b});
    expect(drive.state.items.map((i) => i.name), ['c.txt']);
  });

  test('a new folder stays (on this device) until deleted', () async {
    await start();
    await drive.createFolder('Empty');
    await drive.sync();
    expect(item('Empty').pinned, isTrue);
    await expectLater(
        drive.createFolder('a/b'), throwsA(isA<DriveException>()));

    await drive.delete([item('Empty')]);
    expect(drive.state.items, isEmpty);
    expect(td.sent('deleteMessages'), isEmpty);
  });

  test('a FLOOD_WAIT during edits is waited out and retried', () async {
    final id = save('#sanndrive a.txt');
    await start();
    var floods = 0;
    td.handlers['editMessageCaption'] = (_, __) => floods++ == 0
        ? {
            '@type': 'error',
            'code': 429,
            'message': 'Too Many Requests: retry after 1'
          }
        : null;
    final renaming = drive.rename(item('a.txt'), 'b.txt');
    await waitUntil(() => drive.state.activity != null);
    expect(drive.state.activity, contains('slow down'));
    await renaming;
    expect(DriveCaption.parse(captionOf(id)).name, 'b.txt');
    expect(drive.state.activity, isNull);
  });

  test('the open folder closing elsewhere falls back to its parent', () async {
    final id = save('#sanndrive a.txt\n📁 Gone');
    await start();
    await drive.open('dir:Gone');
    td.externalDelete([id]);
    await waitUntil(() => drive.state.stack.length == 1);
    expect(drive.state.folderId, isNull);
  });

  test('uploads get a caption with their folder', () {
    expect(uploadCaption('a.pdf', const ['Work', 'Q1']),
        '#sanndrive a.pdf\n📁 Work/Q1');
    expect(uploadCaption('a.pdf', const []), '#sanndrive a.pdf');
    expect(validateFolderName(' '), isNotNull);
    expect(validateFolderName('ok'), isNull);
  });

  test('a failed sync is reported and keeps the cached drive', () async {
    save('#sanndrive cached.txt');
    await start();
    td.handlers['searchChatMessages'] =
        (_, __) => {'@type': 'error', 'code': 500, 'message': 'Network down'};
    await drive.sync();
    expect(drive.state.syncError, contains('Network down'));
    expect(drive.state.items.single.name, 'cached.txt');
  });

  test('savedFile mapping uses the caption name over the file name', () {
    final item = driveItemFromSavedFile(SavedFile(
      messageId: 5,
      fileId: 1,
      fileName: 'IMG_1.pdf',
      size: 3,
      date: DateTime(2027),
      caption: '#sanndrive Passport.pdf\n📁 IDs',
    ));
    expect(item.id, 'tg-5');
    expect(item.name, 'Passport.pdf');
    expect(item.parentId, 'dir:IDs');
    expect(folderPathOf(item.parentId), ['IDs']);
  });
}
