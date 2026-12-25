import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/models/upload_item.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';
import 'package:sanndrive/shared/services/upload/upload_queue.dart';

import 'support/fake_tg_client.dart';
import 'support/wait.dart';

class StubClient extends FakeTgClient {
  StubClient({this.floodOnce = false, this.failOncePaths = const {}});

  final bool floodOnce;
  final Set<String> failOncePaths;

  final _watch = Stopwatch()..start();
  final startsMs = <int>[];
  final startPaths = <String>[];
  int concurrent = 0;
  int maxConcurrent = 0;
  bool _flooded = false;
  final _failed = <String>{};
  final captions = <String>[];
  int _ids = 100;

  @override
  Stream<UploadEvent> uploadFile(String path,
      {required String caption}) async* {
    concurrent++;
    if (concurrent > maxConcurrent) maxConcurrent = concurrent;
    startsMs.add(_watch.elapsedMilliseconds);
    startPaths.add(path);
    captions.add(caption);
    try {
      for (var i = 1; i <= 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (floodOnce && !_flooded && i == 2) {
          _flooded = true;
          throw const FloodWaitException(1);
        }
        if (i == 2 && failOncePaths.contains(path) && _failed.add(path)) {
          throw StateError('boom');
        }
        yield UploadProgress(i * 250, 1000);
      }
      yield UploadDone(SavedFile(
        messageId: _ids++,
        fileId: 1,
        fileName: path,
        size: 1000,
        date: DateTime(2027),
        caption: caption,
      ));
    } finally {
      concurrent--;
    }
  }
}

void main() {
  test('runs uploads serially in order, never in parallel', () async {
    final client = StubClient();
    final queue = UploadQueue(
      client,
      minStartGap: const Duration(milliseconds: 200),
      sizeOf: (_) => 1000,
    );
    queue.addFiles(['a.bin', 'b.bin', 'c.bin']);

    await waitUntil(
        () => queue.tasks.every((t) => t.status == UploadStatus.done));

    expect(client.maxConcurrent, 1);
    expect(client.startPaths, ['a.bin', 'b.bin', 'c.bin']);
    queue.dispose();
  });

  test('respects the minimum gap between upload starts', () async {
    final client = StubClient();
    final queue = UploadQueue(
      client,
      minStartGap: const Duration(milliseconds: 200),
      sizeOf: (_) => 1000,
    );
    queue.addFiles(['a.bin', 'b.bin', 'c.bin']);

    await waitUntil(
        () => queue.tasks.every((t) => t.status == UploadStatus.done));

    expect(client.startsMs, hasLength(3));
    for (var i = 1; i < client.startsMs.length; i++) {
      expect(client.startsMs[i] - client.startsMs[i - 1],
          greaterThanOrEqualTo(150));
    }
    queue.dispose();
  });

  test('FLOOD_WAIT pauses the task, cools down, then resumes and finishes',
      () async {
    final client = StubClient(floodOnce: true);
    final queue = UploadQueue(
      client,
      minStartGap: const Duration(milliseconds: 50),
      sizeOf: (_) => 1000,
    );
    queue.addFiles(['a.bin']);

    await waitUntil(() => queue.tasks.single.status == UploadStatus.paused);
    expect(queue.tasks.single.floodWaitUntilEpochMs, isNotNull);
    expect(queue.isCoolingDown, isTrue);
    expect(queue.cooldownRemaining, greaterThan(Duration.zero));

    await waitUntil(() => queue.tasks.single.status == UploadStatus.done);
    expect(client.startsMs, hasLength(2));
    expect(client.startsMs[1] - client.startsMs[0], greaterThanOrEqualTo(900));
    expect(queue.tasks.single.floodWaitUntilEpochMs, isNull);
    queue.dispose();
  });

  test('failures are marked with a friendly error and retry works', () async {
    final client = StubClient(failOncePaths: {'bad.bin'});
    final queue = UploadQueue(
      client,
      minStartGap: const Duration(milliseconds: 50),
      sizeOf: (_) => 1000,
    );
    queue.addFiles(['bad.bin']);

    await waitUntil(() => queue.tasks.single.status == UploadStatus.failed);
    expect(queue.tasks.single.error, isNotNull);
    expect(queue.tasks.single.error, isNot(contains('boom')));

    queue.retry(queue.tasks.single.id);
    await waitUntil(() => queue.tasks.single.status == UploadStatus.done);
    expect(client.startsMs, hasLength(2));
    queue.dispose();
  });

  test('cancel removes queued work and clearCompleted prunes the list',
      () async {
    final client = StubClient();
    final queue = UploadQueue(
      client,
      minStartGap: const Duration(milliseconds: 50),
      sizeOf: (_) => 1000,
    );
    queue.addFiles(['a.bin', 'b.bin']);
    final second = queue.tasks[1].id;
    queue.cancel(second);

    await waitUntil(() => queue.tasks.first.status == UploadStatus.done);
    expect(queue.tasks[1].status, UploadStatus.canceled);
    expect(client.startPaths, ['a.bin']);

    queue.clearCompleted();
    expect(queue.tasks, isEmpty);
    queue.dispose();
  });

  test('uploads carry their folder in the caption and report the file',
      () async {
    final client = StubClient();
    final done = <SavedFile>[];
    final queue = UploadQueue(
      client,
      minStartGap: const Duration(milliseconds: 10),
      sizeOf: (_) => 1000,
      onCompleted: (_, file) => done.add(file),
    );
    queue.add(const [
      UploadRequest('/home/me/a.pdf', folderId: 'dir:Work/Q1'),
      UploadRequest('/home/me/b.txt'),
    ]);
    await waitUntil(() => done.length == 2);
    expect(client.captions, [
      '#sanndrive a.pdf\n📁 Work/Q1',
      '#sanndrive b.txt',
    ]);
    expect(done.map((f) => f.messageId), [100, 101]);
    queue.dispose();
  });

  test('empty and oversized files fail up front with a reason', () async {
    final client = StubClient();
    final queue = UploadQueue(
      client,
      minStartGap: Duration.zero,
      sizeOf: (path) => path == 'empty.txt' ? 0 : 5 * 1024 * 1024 * 1024,
    );
    queue.addFiles(['empty.txt', 'huge.iso']);
    expect(queue.tasks.map((t) => t.status),
        [UploadStatus.failed, UploadStatus.failed]);
    expect(queue.tasks[0].error, contains('empty'));
    expect(queue.tasks[1].error, contains('2 GB'));
    queue.retry(queue.tasks[0].id);
    expect(queue.tasks[0].status, UploadStatus.failed);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(client.startPaths, isEmpty);
    queue.dispose();
  });
}
