/// How SannDrive describes a file inside its Telegram caption, so the drive
/// can be rebuilt from Saved Messages alone (on any device):
///
/// ```text
/// Anything the user wrote stays on top.
/// #sanndrive Tax statement 2026.pdf
/// 📁 Documents/Taxes
/// #tax #y2026
/// ```
///
/// - `#sanndrive <name>` marks a SannDrive file and carries its display name
///   (renaming edits this line; the uploaded file keeps its original name).
/// - `📁 <path>` (or `folder: <path>`) is the folder, segments split by `/`.
/// - Hashtags after the marker are the file's tags; they stay searchable
///   and tappable in Telegram itself.
///
/// Captions without the marker (files saved from other Telegram apps) are
/// read as a note plus whatever hashtags they contain, in the root folder.
class DriveCaption {
  const DriveCaption({
    this.name,
    this.folder = const [],
    this.tags = const [],
    this.note = '',
  });

  static const marker = '#sanndrive';
  static const folderIcon = '📁';

  /// Telegram's default caption limit (premium accounts get more).
  static const maxLength = 1024;

  final String? name;
  final List<String> folder;
  final List<String> tags;
  final String note;

  static final _hashtag =
      RegExp(r'(?<![\p{L}\p{N}_#])#([\p{L}\p{N}_]+)', unicode: true);

  static bool _isMarker(String line) {
    final t = line.trimLeft();
    if (t.length < marker.length) return false;
    if (t.substring(0, marker.length).toLowerCase() != marker) return false;
    return t.length == marker.length ||
        RegExp(r'\s').hasMatch(t[marker.length]);
  }

  static DriveCaption parse(String? text) {
    final source = (text ?? '').replaceAll('\r\n', '\n');
    final lines = source.split('\n');
    final at = lines.indexWhere(_isMarker);
    if (at < 0) {
      return DriveCaption(tags: _tagsIn(source), note: source.trim());
    }

    final markerLine = lines[at].trimLeft().substring(marker.length).trim();
    var folder = const <String>[];
    final tags = <String>[];
    final extra = <String>[];
    for (final raw in lines.skip(at + 1)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith(folderIcon)) {
        folder = parsePath(line.substring(folderIcon.length));
      } else if (line.toLowerCase().startsWith('folder:')) {
        folder = parsePath(line.substring('folder:'.length));
      } else {
        tags.addAll(_tagsIn(line));
        final rest = line.replaceAll(_hashtag, '').trim();
        if (rest.isNotEmpty) extra.add(rest);
      }
    }
    final note = [
      ...lines.take(at).map((l) => l.trimRight()),
      ...extra,
    ].join('\n').trim();
    return DriveCaption(
      name: markerLine.isEmpty ? null : markerLine,
      folder: folder,
      tags: _dedupe(tags),
      note: note,
    );
  }

  static List<String> _tagsIn(String text) => _dedupe([
        for (final m in _hashtag.allMatches(text))
          if (m.group(1)!.toLowerCase() != 'sanndrive') m.group(1)!,
      ]);

  static List<String> _dedupe(Iterable<String> tags) {
    final seen = <String>{};
    return [
      for (final t in tags)
        if (seen.add(t.toLowerCase())) t
    ];
  }

  /// Splits `A / B/C` into `[A, B, C]`, dropping empty segments.
  static List<String> parsePath(String path) => [
        for (final s in path.split('/'))
          if (s.trim().isNotEmpty) s.trim()
      ];

  /// Reads user input such as `#tax, 2026 work` into valid tag names.
  static List<String> parseTags(String input) => _dedupe([
        for (final token in input.split(RegExp(r'[\s,]+')))
          if (RegExp(r'^[\p{L}\p{N}_]+$', unicode: true)
                  .hasMatch(token.replaceFirst('#', '')) &&
              token.replaceFirst('#', '').toLowerCase() != 'sanndrive')
            token.replaceFirst('#', '')
      ]);

  bool get isEmpty =>
      name == null && folder.isEmpty && tags.isEmpty && note.isEmpty;

  DriveCaption copyWith({
    String? name,
    List<String>? folder,
    List<String>? tags,
    String? note,
  }) =>
      DriveCaption(
        name: name ?? this.name,
        folder: folder ?? this.folder,
        tags: tags ?? this.tags,
        note: note ?? this.note,
      );

  /// The caption text to store in Telegram. The note is dropped if the
  /// whole caption wouldn't fit Telegram's limit.
  String format() {
    final block = [
      name == null || name!.isEmpty ? marker : '$marker $name',
      if (folder.isNotEmpty) '$folderIcon ${folder.join('/')}',
      if (tags.isNotEmpty) tags.map((t) => '#$t').join(' '),
    ].join('\n');
    final withNote = note.isEmpty ? block : '$note\n$block';
    return withNote.length <= maxLength ? withNote : block;
  }
}
