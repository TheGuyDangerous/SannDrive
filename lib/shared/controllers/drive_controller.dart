import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/drive_item.dart';
import '../models/file_category.dart';
import '../services/drive/drive_caption.dart';
import '../services/index/drive_index.dart';
import '../services/telegram/tg_client.dart';
import '../services/telegram/tg_errors.dart';
import 'auth_controller.dart';

enum DriveSortField { name, size, modified }

class DriveCrumb {
  final String? id;
  final String name;

  const DriveCrumb({required this.id, required this.name});
}

/// A drive operation that failed, with a message for the user.
class DriveException implements Exception {
  final String message;
  const DriveException(this.message);

  @override
  String toString() => message;
}

List<DriveItem> sortDriveItems(
    List<DriveItem> items, DriveSortField field, bool ascending) {
  final sorted = [...items];
  sorted.sort((a, b) {
    if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
    final c = switch (field) {
      DriveSortField.size => a.size.compareTo(b.size),
      DriveSortField.modified => a.modified.compareTo(b.modified),
      DriveSortField.name =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    };
    return ascending ? c : -c;
  });
  return sorted;
}

/// The drive entry for a Saved Messages file: its name, folder and tags
/// come from the caption, the rest from the message.
DriveItem driveItemFromSavedFile(SavedFile file) {
  final caption = DriveCaption.parse(file.caption);
  final named = caption.name?.trim() ?? '';
  final name = named.isNotEmpty ? named : file.fileName;
  return DriveItem(
    id: 'tg-${file.messageId}',
    name: name,
    size: file.size,
    modified: file.date,
    ext: extOf(name),
    parentId: folderIdOf(caption.folder),
    tgMessageId: file.messageId,
    caption: file.caption,
    tags: caption.tags,
    localPath: file.localPath,
  );
}

/// The caption a file gets when uploaded into [folder].
String uploadCaption(String fileName, List<String> folder) =>
    DriveCaption(name: fileName, folder: folder).format();

/// Checks a folder name typed by the user; returns an error or null.
String? validateFolderName(String name) {
  final t = name.trim();
  if (t.isEmpty) return 'Enter a name.';
  if (t.contains('/')) return 'Folder names can\'t contain “/”.';
  if (t.length > 120) return 'That name is too long.';
  return null;
}

class DriveState {
  final List<DriveCrumb> stack;
  final List<DriveItem> items;
  final List<DriveItem> results;
  final List<DriveItem> recent;
  final List<DriveItem> media;
  final String query;
  final DriveSortField sortField;
  final bool sortAsc;
  final bool loading;

  /// A full sync with Telegram is running.
  final bool syncing;
  final String? syncError;
  final DateTime? lastSynced;

  /// A multi-step change in progress ("Moving 3 of 12…").
  final String? activity;

  const DriveState({
    this.stack = const [DriveCrumb(id: null, name: 'My Drive')],
    this.items = const [],
    this.results = const [],
    this.recent = const [],
    this.media = const [],
    this.query = '',
    this.sortField = DriveSortField.name,
    this.sortAsc = true,
    this.loading = true,
    this.syncing = false,
    this.syncError,
    this.lastSynced,
    this.activity,
  });

  String? get folderId => stack.last.id;

  List<String> get folderPath => folderPathOf(folderId);

  bool get searching => query.trim().isNotEmpty;

  List<DriveItem> get visible =>
      sortDriveItems(searching ? results : items, sortField, sortAsc);

  DriveState copyWith({
    List<DriveCrumb>? stack,
    List<DriveItem>? items,
    List<DriveItem>? results,
    List<DriveItem>? recent,
    List<DriveItem>? media,
    String? query,
    DriveSortField? sortField,
    bool? sortAsc,
    bool? loading,
    bool? syncing,
    String? syncError,
    bool clearSyncError = false,
    DateTime? lastSynced,
    String? activity,
    bool clearActivity = false,
  }) {
    return DriveState(
      stack: stack ?? this.stack,
      items: items ?? this.items,
      results: results ?? this.results,
      recent: recent ?? this.recent,
      media: media ?? this.media,
      query: query ?? this.query,
      sortField: sortField ?? this.sortField,
      sortAsc: sortAsc ?? this.sortAsc,
      loading: loading ?? this.loading,
      syncing: syncing ?? this.syncing,
      syncError: clearSyncError ? null : (syncError ?? this.syncError),
      lastSynced: lastSynced ?? this.lastSynced,
      activity: clearActivity ? null : (activity ?? this.activity),
    );
  }
}

final driveIndexProvider = Provider<DriveIndex>((ref) {
  final index = DriveIndex();
  ref.onDispose(index.close);
  return index;
});

/// File counts and sizes from the drive index, refreshed with the drive.
final storageStatsProvider = FutureProvider<StorageStats>((ref) {
  ref.watch(driveControllerProvider);
  return ref.watch(driveIndexProvider).stats();
});

final driveControllerProvider =
    StateNotifierProvider<DriveController, DriveState>((ref) {
  return DriveController(
    ref.watch(driveIndexProvider),
    ref.watch(tgClientProvider),
  );
});

/// The drive on top of Saved Messages: keeps the SQLite index in step with
/// Telegram (full sync on sign-in, live updates after) and turns drive
/// actions into Telegram changes (captions for names, folders and tags;
/// deleting messages for deletes).
class DriveController extends StateNotifier<DriveState> {
  DriveController(
    this._index,
    this._client, {
    this.editGap = const Duration(milliseconds: 350),
    this.maxFloodWait = const Duration(minutes: 5),
  }) : super(const DriveState()) {
    _changes = _client.savedMessagesChanges.listen(_onChange);
    _auth = _client.authStates.listen((s) {
      if (s is AuthReady) sync();
    });
    _refresh();
    if (_client.authState is AuthReady) sync();
  }

  final DriveIndex _index;
  final TgClient _client;

  /// Pause between caption edits of a multi-file change, to stay well
  /// inside Telegram's limits.
  final Duration editGap;

  /// Longest FLOOD_WAIT that is waited out instead of failing.
  final Duration maxFloodWait;

  late final StreamSubscription<SavedMessagesChange> _changes;
  late final StreamSubscription<TgAuthState> _auth;
  Future<void>? _syncing;

  Future<void> _refresh() async {
    if (!mounted) return;
    var stack = state.stack;
    // The open folder may have disappeared (moved or deleted elsewhere).
    while (stack.length > 1 && await _index.item(stack.last.id!) == null) {
      stack = stack.sublist(0, stack.length - 1);
    }
    final folderId = stack.last.id;
    final items = await _index.children(folderId);
    final recent = await _index.recent();
    final media =
        await _index.filesOf({FileCategory.image, FileCategory.video});
    final results = state.searching
        ? await _index.search(state.query)
        : const <DriveItem>[];
    if (!mounted) return;
    state = state.copyWith(
      stack: stack,
      items: items,
      recent: recent,
      media: media,
      results: results,
      loading: false,
    );
  }

  /// Re-reads Saved Messages and makes the index match it.
  Future<void> sync() =>
      _syncing ??= _sync().whenComplete(() => _syncing = null);

  Future<void> _sync() async {
    if (!mounted) return;
    state = state.copyWith(syncing: true, clearSyncError: true);
    try {
      final files = await _client.listSavedFiles();
      await _index
          .replaceFiles([for (final f in files) driveItemFromSavedFile(f)]);
      await _refresh();
      if (!mounted) return;
      state = state.copyWith(syncing: false, lastSynced: DateTime.now());
    } catch (e) {
      await _refresh();
      if (!mounted) return;
      state = state.copyWith(
          syncing: false,
          syncError:
              'Couldn\'t refresh from Telegram. ${describeDriveError(e)}');
    }
  }

  Future<void> _onChange(SavedMessagesChange change) async {
    if (!mounted) return;
    try {
      switch (change) {
        case SavedFileChanged(:final file):
          await _index.upsertFiles([driveItemFromSavedFile(file)]);
        case SavedMessagesDeleted(:final messageIds):
          await _index.removeMessages(messageIds);
      }
      await _refresh();
    } catch (_) {
      // The index is closing (signed out); the next sync rebuilds it.
    }
  }

  // ---- Navigation -----------------------------------------------------------

  Future<void> open(String folderId) async {
    final item = await _index.item(folderId);
    if (item == null || !item.isFolder) return;
    final path = folderPathOf(folderId);
    if (!mounted) return;
    state = state.copyWith(
      stack: [
        state.stack.first,
        for (var n = 1; n <= path.length; n++)
          DriveCrumb(id: folderIdOf(path.sublist(0, n)), name: path[n - 1]),
      ],
      query: '',
      results: const [],
    );
    await _refresh();
  }

  Future<void> up() async {
    if (state.stack.length <= 1) return;
    state = state.copyWith(
      stack: state.stack.sublist(0, state.stack.length - 1),
      query: '',
      results: const [],
    );
    await _refresh();
  }

  Future<void> navigateTo(int pathIndex) async {
    if (pathIndex < 0 || pathIndex >= state.stack.length) return;
    state = state.copyWith(
      stack: state.stack.sublist(0, pathIndex + 1),
      query: '',
      results: const [],
    );
    await _refresh();
  }

  void setSort(DriveSortField field, {bool? ascending}) {
    if (ascending != null) {
      state = state.copyWith(sortField: field, sortAsc: ascending);
    } else if (state.sortField == field) {
      state = state.copyWith(sortAsc: !state.sortAsc);
    } else {
      state = state.copyWith(sortField: field, sortAsc: true);
    }
  }

  Future<void> setQuery(String query) async {
    state = state.copyWith(query: query);
    final results =
        query.trim().isEmpty ? const <DriveItem>[] : await _index.search(query);
    if (!mounted || state.query != query) return;
    state = state.copyWith(results: results);
  }

  /// All folders, for the move dialog.
  Future<List<DriveItem>> folders() => _index.folders();

  // ---- Changes --------------------------------------------------------------

  /// Creates an empty folder in the open folder. It lives on this device
  /// until a file is put in it (Telegram has no empty folders).
  Future<void> createFolder(String name) async {
    final error = validateFolderName(name);
    if (error != null) throw DriveException(error);
    await _index.createFolder([...state.folderPath, name.trim()]);
    await _refresh();
  }

  /// A finished upload.
  Future<void> addUploaded(SavedFile file) async {
    await _index.upsertFiles([driveItemFromSavedFile(file)]);
    await _refresh();
  }

  Future<void> setLocalPath(String id, String path) async {
    await _index.setLocalPath(id, path);
  }

  Future<void> rename(DriveItem item, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == item.name) return;
    if (item.isFolder) {
      final error = validateFolderName(trimmed);
      if (error != null) throw DriveException(error);
      final path = folderPathOf(item.id);
      await _moveFolder(item, [...path.sublist(0, path.length - 1), trimmed],
          verb: 'Renaming');
    } else {
      await _editCaptions([
        (item, DriveCaption.parse(item.caption).copyWith(name: trimmed)),
      ], verb: 'Renaming');
    }
    await _refresh();
  }

  /// Moves files and folders into [targetFolderId] (null = My Drive).
  Future<void> move(List<DriveItem> items, String? targetFolderId) async {
    final target = folderPathOf(targetFolderId);
    final edits = <(DriveItem, DriveCaption)>[];
    for (final item in items) {
      if (item.isFolder) {
        final path = folderPathOf(item.id);
        await _moveFolder(item, [...target, path.last], verb: 'Moving');
      } else {
        if (item.parentId == targetFolderId) continue;
        edits.add(
            (item, DriveCaption.parse(item.caption).copyWith(folder: target)));
      }
    }
    await _editCaptions(edits, verb: 'Moving');
    await _refresh();
  }

  Future<void> setTags(DriveItem item, List<String> tags) async {
    if (item.isFolder) return;
    await _editCaptions([
      (item, DriveCaption.parse(item.caption).copyWith(tags: tags)),
    ], verb: 'Tagging');
    await _refresh();
  }

  /// Deletes files (their messages, on every device) and folders with
  /// everything inside them.
  Future<void> delete(List<DriveItem> items) async {
    final messageIds = <int>{};
    final folders = <String>[];
    for (final item in items) {
      if (item.isFolder) {
        folders.add(item.id);
        for (final f in await _index.filesUnder(item.id)) {
          if (f.tgMessageId != null) messageIds.add(f.tgMessageId!);
        }
      } else if (item.tgMessageId != null) {
        messageIds.add(item.tgMessageId!);
      }
    }
    if (messageIds.isNotEmpty) {
      state = state.copyWith(
          activity: 'Deleting ${messageIds.length} '
              '${messageIds.length == 1 ? 'file' : 'files'}…');
      try {
        await _withFloodRetry(
            () => _client.deleteMessages(messageIds.toList()));
      } catch (e) {
        if (mounted) state = state.copyWith(clearActivity: true);
        throw DriveException('Couldn\'t delete. ${describeDriveError(e)}');
      }
      await _index.removeMessages(messageIds);
    }
    for (final id in folders) {
      await _index.delete(id);
    }
    if (mounted) state = state.copyWith(clearActivity: true);
    await _refresh();
  }

  Future<void> _moveFolder(DriveItem folder, List<String> to,
      {required String verb}) async {
    final from = folderPathOf(folder.id);
    if (to.length >= from.length &&
        _samePrefix(to.sublist(0, from.length), from)) {
      if (to.length == from.length) return;
      throw const DriveException('A folder can\'t be moved into itself.');
    }
    final files = await _index.filesUnder(folder.id);
    await _editCaptions([
      for (final f in files)
        (
          f,
          DriveCaption.parse(f.caption).copyWith(folder: [
            ...to,
            ...folderPathOf(f.parentId).sublist(from.length)
          ]),
        ),
    ], verb: verb);
    await _index.movePinnedFolders(folder.id, folderIdOf(to)!);
  }

  static bool _samePrefix(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Writes new captions one message at a time, keeping the index updated
  /// after each, so a failure halfway leaves both sides consistent.
  Future<void> _editCaptions(List<(DriveItem, DriveCaption)> edits,
      {required String verb}) async {
    final todo = [
      for (final (item, caption) in edits)
        if (item.tgMessageId != null) (item, caption)
    ];
    try {
      for (var i = 0; i < todo.length; i++) {
        final (item, caption) = todo[i];
        if (todo.length > 1 && mounted) {
          state = state.copyWith(activity: '$verb ${i + 1} of ${todo.length}…');
        }
        final text = caption.format();
        if (text.length > DriveCaption.maxLength) {
          throw const DriveException('That name is too long for Telegram.');
        }
        final saved = await _withFloodRetry(
            () => _client.editCaption(item.tgMessageId!, text));
        await _index.upsertFiles([driveItemFromSavedFile(saved)]);
        if (i < todo.length - 1 && editGap > Duration.zero) {
          await Future<void>.delayed(editGap);
        }
      }
    } on DriveException {
      rethrow;
    } catch (e) {
      throw DriveException('$verb stopped. ${describeDriveError(e)}');
    } finally {
      if (mounted) state = state.copyWith(clearActivity: true);
    }
  }

  Future<T> _withFloodRetry<T>(Future<T> Function() action) async {
    for (var attempt = 0;; attempt++) {
      try {
        return await action();
      } on FloodWaitException catch (e) {
        final wait = Duration(seconds: e.seconds);
        if (attempt >= 3 || wait > maxFloodWait) rethrow;
        if (mounted) {
          state = state.copyWith(
              activity: 'Telegram asked us to slow down — waiting '
                  '${formatWait(e.seconds)}…');
        }
        await Future<void>.delayed(wait);
      }
    }
  }

  @override
  void dispose() {
    _changes.cancel();
    _auth.cancel();
    super.dispose();
  }
}

/// A short reason for a failed drive action.
String describeDriveError(Object error) {
  if (error is DriveException) return error.message;
  if (error is FloodWaitException) {
    return 'Telegram asks to wait ${formatWait(error.seconds)}.';
  }
  if (error is TgError) {
    final m = error.message.toUpperCase();
    if (m.contains('MESSAGE_NOT_MODIFIED')) return 'Nothing changed.';
    if (m.contains('MESSAGE_ID_INVALID') || m.contains('NOT FOUND')) {
      return 'The file is no longer in Saved Messages.';
    }
    if (m.contains('CAPTION_TOO_LONG')) return 'The caption is too long.';
    return 'Telegram said: ${error.message}';
  }
  return 'Check your connection and try again.';
}
