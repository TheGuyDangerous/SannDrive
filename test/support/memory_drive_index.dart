import 'package:sanndrive/shared/models/drive_item.dart';
import 'package:sanndrive/shared/models/file_category.dart';
import 'package:sanndrive/shared/services/index/drive_index.dart';

/// A [DriveIndex] kept in a map, for widget tests (sqflite's FFI isolate
/// doesn't run inside the fake-async zone of testWidgets).
class MemoryDriveIndex extends DriveIndex {
  MemoryDriveIndex([Iterable<DriveItem> items = const []]) {
    for (final item in items) {
      this.items[item.id] = item;
    }
  }

  final items = <String, DriveItem>{};

  List<DriveItem> _sorted(Iterable<DriveItem> list) => [...list]..sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  @override
  Future<void> insert(DriveItem item) async => items[item.id] = item;

  @override
  Future<void> delete(String id) async {
    final doomed = {id};
    var grew = true;
    while (grew) {
      final before = doomed.length;
      for (final item in items.values) {
        if (item.parentId != null && doomed.contains(item.parentId)) {
          doomed.add(item.id);
        }
      }
      grew = doomed.length != before;
    }
    items.removeWhere((key, _) => doomed.contains(key));
  }

  @override
  Future<void> rename(String id, String name) async {
    final item = items[id];
    if (item == null) return;
    items[id] =
        item.copyWith(name: name, ext: item.isFolder ? '' : extOf(name));
  }

  @override
  Future<DriveItem?> item(String id) async => items[id];

  @override
  Future<List<DriveItem>> children(String? parentId) async =>
      _sorted(items.values.where((i) => i.parentId == parentId));

  @override
  Future<List<DriveItem>> search(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _sorted(items.values.where((i) => i.name.toLowerCase().contains(q)));
  }

  @override
  Future<List<DriveItem>> recent({int limit = 50}) async =>
      (items.values.where((i) => !i.isFolder).toList()
            ..sort((a, b) => b.modified.compareTo(a.modified)))
          .take(limit)
          .toList();

  @override
  Future<StorageStats> stats() async {
    final files = items.values.where((i) => !i.isFolder).toList();
    final by = <FileCategory, CategoryUsage>{};
    for (final f in files) {
      final c = fileCategoryOf(f.ext);
      final u = by[c] ?? const CategoryUsage(0, 0);
      by[c] = CategoryUsage(u.files + 1, u.bytes + f.size);
    }
    return StorageStats(
      files: files.length,
      bytes: files.fold(0, (sum, f) => sum + f.size),
      byCategory: by,
    );
  }

  @override
  Future<void> clear() async => items.clear();

  @override
  Future<void> close() async {}
}
