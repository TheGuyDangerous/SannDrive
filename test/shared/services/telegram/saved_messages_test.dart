import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/controllers/drive_controller.dart';
import 'package:sanndrive/shared/services/index/drive_index.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../support/wait.dart';

Map<String, dynamic> documentMessage({
  required int id,
  required String fileName,
  int size = 1024,
  int date = 1752500000,
  String? caption,
}) =>
    {
      '@type': 'message',
      'id': id,
      'date': date,
      'content': {
        '@type': 'messageDocument',
        'document': {
          '@type': 'document',
          'file_name': fileName,
          'document': {'@type': 'file', 'id': 1, 'size': size},
        },
        if (caption != null)
          'caption': {'@type': 'formattedText', 'text': caption},
      },
    };

void main() {
  test('saved messages documents map into drive items', () {
    final item = driveItemFromMessage(documentMessage(
      id: 987,
      fileName: 'Quarterly report.pdf',
      size: 2048,
      date: 1752500000,
    ));

    expect(item, isNotNull);
    expect(item!.id, 'tg-987');
    expect(item.name, 'Quarterly report.pdf');
    expect(item.size, 2048);
    expect(item.ext, 'pdf');
    expect(item.tgMessageId, 987);
    expect(item.captionTag, isNull);
    expect(item.parentId, isNull);
    expect(
        item.modified, DateTime.fromMillisecondsSinceEpoch(1752500000 * 1000));
  });

  test('a SannDrive caption tag overrides the document filename', () {
    final item = driveItemFromMessage(documentMessage(
      id: 1,
      fileName: 'IMG_2041.pdf',
      caption: 'backup\n#sanndrive Tax statement 2026.pdf',
    ));

    expect(item!.name, 'Tax statement 2026.pdf');
    expect(item.ext, 'pdf');
    expect(item.captionTag, '#sanndrive Tax statement 2026.pdf');
  });

  test('non-document messages are skipped', () {
    expect(driveItemFromMessage({'@type': 'message', 'id': 3}), isNull);
    expect(
        driveItemFromMessage({
          '@type': 'message',
          'id': 4,
          'content': {'@type': 'messageText'},
        }),
        isNull);
  });

  test('importRemote upserts fetched documents into the drive index', () async {
    sqfliteFfiInit();
    final index =
        DriveIndex(factory: databaseFactoryFfi, dbPath: inMemoryDatabasePath);
    final controller = DriveController(index);
    await waitUntil(() => !controller.state.loading);
    expect(controller.state.items, isEmpty);

    final first = driveItemFromMessage(
        documentMessage(id: 10, fileName: 'a.pdf', size: 5))!;
    final second = driveItemFromMessage(
        documentMessage(id: 11, fileName: 'b.txt', size: 7))!;
    await controller.importRemote([first, second]);
    expect([for (final i in controller.state.items) i.id],
        containsAll(['tg-10', 'tg-11']));

    final renamed = driveItemFromMessage(documentMessage(
        id: 10, fileName: 'a.pdf', caption: '#sanndrive renamed.pdf'))!;
    await controller.importRemote([renamed]);
    expect(controller.state.items, hasLength(2));
    expect(controller.state.items.firstWhere((i) => i.id == 'tg-10').name,
        'renamed.pdf');

    controller.dispose();
    await index.close();
  });
}
