import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../shared/controllers/drive_controller.dart';
import '../../shared/controllers/setup_controller.dart';
import '../../shared/core/form_factor.dart';
import '../../shared/models/drive_item.dart';
import '../../shared/services/download/downloads.dart';
import '../../shared/services/drive/drive_caption.dart';
import '../../shared/services/telegram/tdweb/tdweb_transport.dart';
import '../../shared/services/upload/upload_queue.dart';

void showDriveMessage(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Runs a drive change and reports a failure as a snackbar.
Future<bool> runDriveAction(
    BuildContext context, Future<void> Function() action) async {
  try {
    await action();
    return true;
  } catch (e) {
    if (context.mounted) showDriveMessage(context, describeDriveError(e));
    return false;
  }
}

/// A one-field dialog (new folder, rename).
Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String confirm,
  String initial = '',
  String? hint,
  String? Function(String)? validate,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _TextPrompt(
      title: title,
      confirm: confirm,
      initial: initial,
      hint: hint,
      validate: validate,
    ),
  );
}

class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.title,
    required this.confirm,
    required this.initial,
    this.hint,
    this.validate,
  });

  final String title;
  final String confirm;
  final String initial;
  final String? hint;
  final String? Function(String)? validate;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _ctrl = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void initState() {
    super.initState();
    // Select the name without its extension, like file managers do.
    final dot = widget.initial.lastIndexOf('.');
    _ctrl.selection = TextSelection(
        baseOffset: 0, extentOffset: dot > 0 ? dot : widget.initial.length);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final error = widget.validate?.call(_ctrl.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: TextField(
          key: const ValueKey('prompt-field'),
          controller: _ctrl,
          autofocus: true,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(hintText: widget.hint, errorText: _error),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirm)),
      ],
    );
  }
}

Future<bool> confirmDelete(BuildContext context, List<DriveItem> items) async {
  if (items.isEmpty) return false;
  final folders = items.where((i) => i.isFolder).length;
  final what =
      items.length == 1 ? '“${items.single.name}”' : '${items.length} items';
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Delete $what?'),
      content: Text(
        '${folders > 0 ? 'Folders are deleted with everything in them. ' : ''}'
        'The files are deleted from your Telegram Saved Messages on every '
        'device. This can\'t be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return ok == true;
}

/// The folder chosen in [pickFolder]; [id] null means My Drive.
class FolderChoice {
  final String? id;
  const FolderChoice(this.id);
}

/// Lets the user pick a destination folder, leaving out [exclude] and
/// everything under them.
Future<FolderChoice?> pickFolder(BuildContext context, WidgetRef ref,
    {List<DriveItem> exclude = const []}) async {
  final all = await ref.read(driveControllerProvider.notifier).folders();
  final banned = [
    for (final e in exclude)
      if (e.isFolder) e.id
  ];
  final folders = [
    for (final f in all)
      if (!banned.any((b) => f.id == b || f.id.startsWith('$b/'))) f
  ];
  if (!context.mounted) return null;
  return showDialog<FolderChoice>(
    context: context,
    builder: (context) {
      Widget tile(String? id, String label, int depth) => ListTile(
            dense: true,
            contentPadding: EdgeInsets.only(left: 16.0 + depth * 18, right: 16),
            leading:
                Icon(id == null ? Icons.cloud_outlined : Icons.folder_outlined),
            title: Text(label),
            onTap: () => Navigator.of(context).pop(FolderChoice(id)),
          );
      return AlertDialog(
        title: const Text('Move to'),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        content: SizedBox(
          width: 380,
          height: 360,
          child: ListView(
            children: [
              tile(null, 'My Drive', 0),
              for (final f in folders)
                tile(f.id, f.name, folderPathOf(f.id).length),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ],
      );
    },
  );
}

Future<List<String>?> promptTags(BuildContext context, DriveItem item) async {
  final text = await promptText(
    context,
    title: 'Tags',
    confirm: 'Save',
    initial: item.tags.map((t) => '#$t').join(' '),
    hint: '#work #receipts',
  );
  if (text == null) return null;
  return DriveCaption.parseTags(text);
}

/// Downloads [item] and hands it to the user: a save dialog on desktop, the
/// share sheet (Save to Files, other apps) on phones, a browser download on
/// the web.
Future<void> deliverFile(
    BuildContext context, WidgetRef ref, DriveItem item) async {
  final downloads = ref.read(downloadsProvider.notifier);
  String? target;
  if (isDesktopPlatform) {
    target = await FilePicker.platform
        .saveFile(dialogTitle: 'Save ${item.name}', fileName: item.name);
    if (target == null) return;
  }
  final String local;
  try {
    local = await downloads.download(item);
  } catch (e) {
    if (context.mounted) showDriveMessage(context, describeDriveError(e));
    return;
  }
  if (!context.mounted) return;
  if (kIsWeb) {
    try {
      await saveDownloadInBrowser(
          ref.read(tdTransportProvider), local, item.name);
    } catch (_) {
      if (context.mounted) {
        showDriveMessage(context, 'Couldn\'t save ${item.name}. Try again.');
      }
    }
    return;
  }
  if (target != null) {
    try {
      await File(local).copy(target);
      if (context.mounted) {
        showDriveMessage(context, 'Saved to ${p.basename(target)}');
      }
    } catch (_) {
      if (context.mounted) {
        showDriveMessage(context, 'Couldn\'t save the file there.');
      }
    }
    return;
  }
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(ShareParams(
    files: [XFile(local, name: item.name)],
    sharePositionOrigin:
        box == null ? null : box.localToGlobal(Offset.zero) & box.size,
  ));
}

/// Uploads a whole local folder into the open drive folder, keeping its
/// sub-folders.
Future<void> uploadFolder(BuildContext context, WidgetRef ref) async {
  final dir = await FilePicker.platform
      .getDirectoryPath(dialogTitle: 'Choose a folder to upload');
  if (dir == null) return;
  final base = ref.read(driveControllerProvider).folderPath;
  final root = p.basename(dir);
  final requests = <UploadRequest>[];
  try {
    await for (final entity
        in Directory(dir).list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: dir);
      if (p.split(rel).any((s) => s.startsWith('.'))) continue;
      final folders = p.split(p.dirname(rel)).where((s) => s != '.');
      requests.add(UploadRequest(entity.path,
          folderId: folderIdOf([...base, root, ...folders])));
    }
  } catch (_) {
    if (context.mounted) {
      showDriveMessage(context, 'Couldn\'t read that folder.');
    }
    return;
  }
  if (requests.isEmpty) {
    if (context.mounted) showDriveMessage(context, 'That folder has no files.');
    return;
  }
  ref.read(uploadQueueProvider.notifier).add(requests);
}
