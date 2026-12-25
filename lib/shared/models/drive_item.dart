/// A file or folder of the drive.
///
/// Files are Saved Messages (`id` = `tg-<message id>`); folders are derived
/// from the folder paths in their captions (`id` = `dir:<path>`), or created
/// empty on this device ([pinned]).
class DriveItem {
  final String id;
  final String name;
  final bool isFolder;
  final int size;
  final DateTime modified;
  final String ext;
  final String? parentId;
  final int? tgMessageId;

  /// The raw Telegram caption of a file.
  final String? caption;
  final List<String> tags;

  /// A downloaded copy inside TDLib's files directory.
  final String? localPath;

  /// A folder the user created here; kept even while it has no files.
  final bool pinned;

  const DriveItem({
    required this.id,
    required this.name,
    required this.modified,
    this.isFolder = false,
    this.size = 0,
    this.ext = '',
    this.parentId,
    this.tgMessageId,
    this.caption,
    this.tags = const [],
    this.localPath,
    this.pinned = false,
  });

  DriveItem copyWith({
    String? name,
    String? ext,
    String? parentId,
    String? localPath,
  }) {
    return DriveItem(
      id: id,
      name: name ?? this.name,
      modified: modified,
      isFolder: isFolder,
      size: size,
      ext: ext ?? this.ext,
      parentId: parentId ?? this.parentId,
      tgMessageId: tgMessageId,
      caption: caption,
      tags: tags,
      localPath: localPath ?? this.localPath,
      pinned: pinned,
    );
  }
}

String extOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

const _folderPrefix = 'dir:';

/// The id of the folder at [path]; null for the root.
String? folderIdOf(List<String> path) =>
    path.isEmpty ? null : '$_folderPrefix${path.join('/')}';

/// The path of the folder [folderId]; empty for the root.
List<String> folderPathOf(String? folderId) {
  if (folderId == null || !folderId.startsWith(_folderPrefix)) return const [];
  return [
    for (final s in folderId.substring(_folderPrefix.length).split('/'))
      if (s.isNotEmpty) s
  ];
}

bool isFolderId(String id) => id.startsWith(_folderPrefix);
