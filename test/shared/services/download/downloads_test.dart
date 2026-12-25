import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/controllers/drive_controller.dart';
import 'package:sanndrive/shared/models/drive_item.dart';
import 'package:sanndrive/shared/services/download/downloads.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';

import '../../../support/fake_tg_client.dart';

class DownloadClient extends FakeTgClient {
  final controllers = <int, StreamController<DownloadEvent>>{};
  final canceled = <int>[];

  @override
  Stream<DownloadEvent> downloadFile(int messageId) {
    final c = StreamController<DownloadEvent>(
        onCancel: () => canceled.add(messageId));
    controllers[messageId] = c;
    return c.stream;
  }
}

DriveItem file(int id, {String? localPath}) => DriveItem(
      id: 'tg-$id',
      name: 'f$id.bin',
      size: 100,
      modified: DateTime(2027),
      tgMessageId: id,
      localPath: localPath,
    );

void main() {
  late DownloadClient client;
  late DownloadsController downloads;
  late Map<String, String> recorded;

  setUp(() {
    client = DownloadClient();
    recorded = {};
    downloads = DownloadsController(
      client,
      onDownloaded: (id, path) => recorded[id] = path,
      exists: (path) => path == '/on/disk',
    );
  });

  tearDown(() => downloads.dispose());

  test('tracks progress and records the local path', () async {
    final result = downloads.download(file(1));
    await Future<void>.delayed(Duration.zero);
    client.controllers[1]!.add(const DownloadProgress(40, 100));
    await Future<void>.delayed(Duration.zero);
    expect(downloads.state['tg-1']!.progress, 0.4);
    expect(downloads.state['tg-1']!.status, DownloadStatus.running);

    client.controllers[1]!.add(const DownloadDone('/td/f1.bin'));
    expect(await result, '/td/f1.bin');
    expect(downloads.state['tg-1']!.status, DownloadStatus.done);
    expect(recorded['tg-1'], '/td/f1.bin');
  });

  test('an existing local copy is reused; a stale one is not', () async {
    expect(
        await downloads.download(file(2, localPath: '/on/disk')), '/on/disk');
    expect(client.controllers, isEmpty);
    unawaited(
        downloads.download(file(3, localPath: '/gone')).catchError((_) => ''));
    await Future<void>.delayed(Duration.zero);
    expect(client.controllers.keys, [3]);
  });

  test('the same file is downloaded once even if asked twice', () async {
    final a = downloads.download(file(4));
    final b = downloads.download(file(4));
    await Future<void>.delayed(Duration.zero);
    client.controllers[4]!.add(const DownloadDone('/td/4'));
    expect(await a, '/td/4');
    expect(await b, '/td/4');
  });

  test('failures and cancels surface as DriveException', () async {
    final failing = downloads.download(file(5));
    await Future<void>.delayed(Duration.zero);
    client.controllers[5]!.addError(const TgError(400, 'FILE_ID_INVALID'));
    await expectLater(failing, throwsA(isA<DriveException>()));
    expect(downloads.state['tg-5']!.status, DownloadStatus.failed);

    final canceled = downloads.download(file(6));
    await Future<void>.delayed(Duration.zero);
    downloads.cancel('tg-6');
    await expectLater(canceled, throwsA(isA<DriveException>()));
    expect(client.canceled, contains(6));
    expect(downloads.state['tg-6']!.status, DownloadStatus.canceled);
  });

  test('folders can\'t be downloaded', () async {
    await expectLater(
        downloads.download(DriveItem(
            id: 'dir:A', name: 'A', isFolder: true, modified: DateTime(2027))),
        throwsA(isA<DriveException>()));
  });
}
