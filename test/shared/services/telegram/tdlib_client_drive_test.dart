import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/services/telegram/credentials.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_client.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';

import '../../../support/fake_tdlib.dart';
import '../../../support/wait.dart';

void main() {
  late FakeTdlib td;
  late TdlibClient client;
  late List<SavedMessagesChange> changes;

  setUp(() async {
    td = FakeTdlib(loggedIn: true);
    client = TdlibClient(
      transport: td,
      credentials: const TgCredentials(
          apiId: 1, apiHash: '0123456789abcdef0123456789abcdef'),
      environment: FakeTdlibEnvironment(),
    );
    changes = [];
    client.savedMessagesChanges.listen(changes.add);
    await client.start();
    await waitUntil(() => client.authState is AuthReady);
    // The client learns the Saved Messages chat right after Ready.
    await waitUntil(() => td.sent('createPrivateChat').isNotEmpty);
  });

  tearDown(() => client.dispose());

  group('listing', () {
    test('reads every file kind from Saved Messages only', () async {
      td.addSaved(td.fileMessage(fileName: 'report.pdf', size: 10));
      td.addSaved(td.fileMessage(type: 'messagePhoto', size: 99));
      td.addSaved(td.fileMessage(type: 'messageVideo', fileName: 'clip.mp4'));
      td.addSaved(td.fileMessage(type: 'messageAudio', fileName: 'song.mp3'));
      td.addSaved(td.fileMessage(type: 'messageVoiceNote'));
      td.addSaved(td.fileMessage(type: 'messageText', caption: 'just text'));

      final files = await client.listSavedFiles();
      expect(files.map((f) => f.kind).toSet(), {
        SavedFileKind.document,
        SavedFileKind.photo,
        SavedFileKind.video,
        SavedFileKind.audio,
        SavedFileKind.voiceNote,
      });
      final photo = files.firstWhere((f) => f.kind == SavedFileKind.photo);
      expect(photo.size, 99, reason: 'the largest photo size is used');
      expect(photo.fileName, startsWith('Photo '));
      expect(photo.fileName, endsWith('.jpg'));
      expect(
          files.firstWhere((f) => f.kind == SavedFileKind.voiceNote).fileName,
          endsWith('.ogg'));

      for (final search in td.sent('searchChatMessages')) {
        expect(search['chat_id'], FakeTdlib.meId);
      }
    });

    test('pages through long histories', () async {
      for (var i = 0; i < 250; i++) {
        td.addSaved(td.fileMessage(fileName: 'f$i.bin'));
      }
      final files = await client.listSavedFiles();
      expect(files, hasLength(250));
      final docSearches = td
          .sent('searchChatMessages')
          .where((r) =>
              (r['filter'] as Map)['@type'] == 'searchMessagesFilterDocument')
          .toList();
      expect(docSearches, hasLength(3));
      expect(docSearches[1]['from_message_id'], isNot(0));
    });

    test('maps message fields and a finished download', () {
      final message = td.fileMessage(
          id: 77, fileName: 'a.txt', size: 5, caption: '#sanndrive b.txt');
      ((message['content'] as Map)['document'] as Map)['document'] =
          td.fileJson(9, 5, path: '/fake/a.txt', downloaded: true);
      final file = savedFileFromMessage(message)!;
      expect(file.messageId, 77);
      expect(file.fileId, 9);
      expect(file.fileName, 'a.txt');
      expect(file.caption, '#sanndrive b.txt');
      expect(file.localPath, '/fake/a.txt');
      expect(savedFileFromMessage({'@type': 'message', 'id': 1}), isNull);
    });
  });

  group('upload', () {
    test('sends a document with the caption and reports the final message',
        () async {
      final events = await client
          .uploadFile('/tmp/x/report.pdf', caption: '#sanndrive report.pdf')
          .toList();

      final send = td.sent('sendMessage').single;
      expect(send['chat_id'], FakeTdlib.meId);
      final content = send['input_message_content'] as Map;
      expect(content['@type'], 'inputMessageDocument');
      expect((content['document'] as Map)['path'], '/tmp/x/report.pdf');
      expect(content['disable_content_type_detection'], isTrue);
      expect((content['caption'] as Map)['text'], '#sanndrive report.pdf');

      final progress = events.whereType<UploadProgress>().toList();
      expect(progress.length, greaterThanOrEqualTo(3));
      expect(progress.last.fraction, greaterThan(progress.first.fraction));
      final done = events.last as UploadDone;
      expect(td.saved.containsKey(done.file.messageId), isTrue,
          reason: 'the final (not the temporary) message id is reported');
      expect(done.file.caption, '#sanndrive report.pdf');
      // The pending message is not announced as a remote change.
      expect(changes, isEmpty);
    });

    test('a failed send errors the stream and cleans up the message', () async {
      td.failNextUpload = {
        'code': 429,
        'message': 'Too Many Requests: retry after 9'
      };
      await expectLater(
          client.uploadFile('/tmp/a.bin', caption: '#sanndrive a.bin').toList(),
          throwsA(isA<FloodWaitException>()));
      await waitUntil(() => td.sent('deleteMessages').isNotEmpty);
      expect(td.sent('deleteMessages').single['revoke'], isFalse);
    });

    test('cancelling deletes the message that is still sending', () async {
      td.holdTransfers = true;
      final sub = client
          .uploadFile('/tmp/big.iso', caption: '#sanndrive big.iso')
          .listen((_) {});
      await waitUntil(() => td.sent('sendMessage').isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();
      await waitUntil(() => td.sent('deleteMessages').isNotEmpty);
      final pendingId = td.sent('deleteMessages').single['message_ids'];
      expect(pendingId, hasLength(1));
      td.finishTransfers();
    });
  });

  group('download', () {
    test('reports progress and the local path', () async {
      final m = td.addSaved(td.fileMessage(fileName: 'big.zip', size: 800));
      final events = await client.downloadFile(m['id'] as int).toList();
      final request = td.sent('downloadFile').single;
      expect(request['synchronous'], isFalse);
      expect(events.whereType<DownloadProgress>(), isNotEmpty);
      expect(
          (events.last as DownloadDone).path, startsWith('/fake/tdlib_files/'));
    });

    test('a file already on disk is returned without downloading', () async {
      final m = td.fileMessage(fileName: 'a.txt', size: 5);
      ((m['content'] as Map)['document'] as Map)['document'] =
          td.fileJson(321, 5, path: '/fake/done.txt', downloaded: true);
      td.addSaved(m);
      final events = await client.downloadFile(m['id'] as int).toList();
      expect(events.single, isA<DownloadDone>());
      expect(td.sent('downloadFile'), isEmpty);
    });

    test('cancelling stops TDLib\'s download', () async {
      td.holdTransfers = true;
      final m = td.addSaved(td.fileMessage(fileName: 'big.zip', size: 800));
      final first = Completer<void>();
      final sub = client.downloadFile(m['id'] as int).listen((_) {
        if (!first.isCompleted) first.complete();
      });
      await first.future;
      await waitUntil(() => td.sent('downloadFile').isNotEmpty);
      await sub.cancel();
      await waitUntil(() => td.sent('cancelDownloadFile').isNotEmpty);
      expect(td.sent('cancelDownloadFile').single['file_id'],
          td.sent('downloadFile').single['file_id']);
    });

    test('a missing message fails the stream', () async {
      await expectLater(
          client.downloadFile(999999).toList(), throwsA(isA<TgError>()));
    });
  });

  group('edit and delete', () {
    test('editCaption writes the caption and returns the file', () async {
      final m = td.addSaved(td.fileMessage(fileName: 'a.txt'));
      final file = await client.editCaption(m['id'] as int, '#sanndrive b.txt');
      expect(file.caption, '#sanndrive b.txt');
      final req = td.sent('editMessageCaption').single;
      expect(req['chat_id'], FakeTdlib.meId);
      expect((req['caption'] as Map)['text'], '#sanndrive b.txt');
    });

    test('deleteMessages revokes in batches of 100', () async {
      final ids = [
        for (var i = 0; i < 150; i++) td.addSaved(td.fileMessage())['id'] as int
      ];
      await client.deleteMessages(ids);
      final calls = td.sent('deleteMessages');
      expect(calls, hasLength(2));
      expect((calls.first['message_ids'] as List), hasLength(100));
      expect(calls.every((c) => c['revoke'] == true), isTrue);
      expect(td.saved, isEmpty);
    });
  });

  group('live changes', () {
    test('only Saved Messages files are reported', () async {
      td.externalAdd(td.fileMessage(fileName: 'phone.jpg'));
      td.externalAdd(
          td.fileMessage(chatId: td.otherChatId, fileName: 'dm.pdf'));
      td.externalAdd(td.fileMessage(type: 'messageText', caption: 'hi'));
      await waitUntil(() => changes.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(changes, hasLength(1));
      expect((changes.single as SavedFileChanged).file.fileName, 'phone.jpg');
    });

    test('permanent deletions and caption edits are reported', () async {
      final m = td.addSaved(td.fileMessage(fileName: 'a.txt'));
      td.externalDelete([1, 2], permanent: false);
      td.externalCaption(m['id'] as int, '#sanndrive renamed.txt');
      await waitUntil(() => changes.isNotEmpty);
      td.externalDelete([m['id'] as int]);
      await waitUntil(() => changes.length >= 2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(changes, hasLength(2));
      final edited = changes.whereType<SavedFileChanged>().single;
      expect(edited.file.caption, '#sanndrive renamed.txt');
      expect(changes.whereType<SavedMessagesDeleted>().single.messageIds,
          [m['id']]);
    });
  });
}
