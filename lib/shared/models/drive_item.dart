class DriveItem {
  final String id;
  final String name;
  final bool isFolder;
  final int size;
  final DateTime modified;
  final String ext;
  final String? parentId;
  final int? tgMessageId;

  final String? caption;
  final List<String> tags;

  final String? localPath;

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

String? folderIdOf(List<String> path) =>
    path.isEmpty ? null : '$_folderPrefix${path.join('/')}';

List<String> folderPathOf(String? folderId) {
  if (folderId == null || !folderId.startsWith(_folderPrefix)) return const [];
  return [
    for (final s in folderId.substring(_folderPrefix.length).split('/'))
      if (s.isNotEmpty) s
  ];
}

bool isFolderId(String id) => id.startsWith(_folderPrefix);
