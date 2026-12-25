import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/drive_controller.dart';
import '../../models/drive_item.dart';
import '../telegram/tg_client.dart';

enum DownloadStatus { running, done, failed, canceled }

class DownloadTask {
  final String itemId;
  final String name;
  final int received;
  final int total;
  final DownloadStatus status;
  final String? path;
  final String? error;

  const DownloadTask({
    required this.itemId,
    required this.name,
    this.received = 0,
    this.total = 0,
    this.status = DownloadStatus.running,
    this.path,
    this.error,
  });

  double get progress => status == DownloadStatus.done
      ? 1
      : (total <= 0 ? 0 : (received / total).clamp(0.0, 1.0));

  DownloadTask copyWith({
    int? received,
    int? total,
    DownloadStatus? status,
    String? path,
    String? error,
  }) =>
      DownloadTask(
        itemId: itemId,
        name: name,
        received: received ?? this.received,
        total: total ?? this.total,
        status: status ?? this.status,
        path: path ?? this.path,
        error: error ?? this.error,
      );
}

final downloadsProvider =
    StateNotifierProvider<DownloadsController, Map<String, DownloadTask>>(
        (ref) {
  return DownloadsController(
    ref.watch(tgClientProvider),
    onDownloaded: (id, path) =>
        ref.read(driveControllerProvider.notifier).setLocalPath(id, path),
  );
});

/// Downloads Saved Messages files into TDLib's files directory, with
/// progress per drive item. A file already downloaded is reused.
class DownloadsController extends StateNotifier<Map<String, DownloadTask>> {
  DownloadsController(
    this._client, {
    FutureOr<void> Function(String itemId, String path)? onDownloaded,
    bool Function(String path)? exists,
  })  : _onDownloaded = onDownloaded,
        // In the browser TDLib's files live in tdweb's storage, not on a
        // file system; asking TDLib again is cheap.
        _exists = exists ?? ((path) => !kIsWeb && File(path).existsSync()),
        super(const {});

  final TgClient _client;
  final FutureOr<void> Function(String itemId, String path)? _onDownloaded;
  final bool Function(String path) _exists;
  final _subs = <String, StreamSubscription<DownloadEvent>>{};
  final _waiters = <String, Completer<String>>{};

  /// The local path of [item]'s file, downloading it first if needed.
  /// Throws [DriveException] when it fails or is canceled.
  Future<String> download(DriveItem item) {
    final known = item.localPath;
    if (known != null && _exists(known)) return Future.value(known);
    final messageId = item.tgMessageId;
    if (item.isFolder || messageId == null) {
      return Future.error(
          const DriveException('Only files can be downloaded.'));
    }
    final running = _waiters[item.id];
    if (running != null) return running.future;

    final done = Completer<String>();
    _waiters[item.id] = done;
    _set(DownloadTask(itemId: item.id, name: item.name, total: item.size));
    _subs[item.id] = _client.downloadFile(messageId).listen(
      (event) {
        switch (event) {
          case DownloadProgress(:final received, :final total):
            _update(
                item.id,
                (t) => t.copyWith(
                    received: received, total: total > 0 ? total : t.total));
          case DownloadDone(:final path):
            _update(item.id,
                (t) => t.copyWith(status: DownloadStatus.done, path: path));
            _finish(item.id, path: path);
        }
      },
      onError: (Object e) {
        final message = 'Couldn\'t download ${item.name}. '
            '${describeDriveError(e)}';
        _update(item.id,
            (t) => t.copyWith(status: DownloadStatus.failed, error: message));
        _finish(item.id, error: DriveException(message));
      },
      cancelOnError: true,
    );
    return done.future;
  }

  void cancel(String itemId) {
    final sub = _subs.remove(itemId);
    if (sub == null) return;
    sub.cancel();
    _update(itemId, (t) => t.copyWith(status: DownloadStatus.canceled));
    _finish(itemId, error: const DriveException('Download canceled.'));
  }

  void _finish(String itemId, {String? path, DriveException? error}) {
    _subs.remove(itemId);
    final waiter = _waiters.remove(itemId);
    if (path != null) {
      _onDownloaded?.call(itemId, path);
      waiter?.complete(path);
    } else if (waiter != null && !waiter.isCompleted) {
      waiter.completeError(error ?? const DriveException('Download failed.'));
    }
  }

  void _set(DownloadTask task) {
    if (!mounted) return;
    state = {...state, task.itemId: task};
  }

  void _update(String id, DownloadTask Function(DownloadTask) fn) {
    final current = state[id];
    if (current == null || !mounted) return;
    state = {...state, id: fn(current)};
  }

  @override
  void dispose() {
    for (final sub in _subs.values) {
      sub.cancel();
    }
    _subs.clear();
    for (final w in _waiters.values) {
      if (!w.isCompleted) w.completeError(const DriveException('Signed out.'));
    }
    _waiters.clear();
    super.dispose();
  }
}
