import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../shared/controllers/drive_controller.dart';
import '../../shared/core/format.dart';
import '../../shared/models/drive_item.dart';
import '../../shared/services/download/downloads.dart';
import '../common/drive_actions.dart';
import '../common/section_card.dart';
import 'upload_section.dart';

/// The actions of one drive item, as a bottom sheet.
Future<void> showItemActions(
    BuildContext context, WidgetRef ref, DriveItem item) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: item.tags.isEmpty
                ? null
                : Text(item.tags.map((t) => '#$t').join(' ')),
          ),
          if (!item.isFolder)
            ListTile(
              leading: const Icon(Iconsax.document_download),
              title: const Text('Download / share'),
              onTap: () => Navigator.of(context).pop('download'),
            ),
          ListTile(
            leading: const Icon(Iconsax.edit_2),
            title: const Text('Rename'),
            onTap: () => Navigator.of(context).pop('rename'),
          ),
          ListTile(
            leading: const Icon(Iconsax.folder_open),
            title: const Text('Move to…'),
            onTap: () => Navigator.of(context).pop('move'),
          ),
          if (!item.isFolder)
            ListTile(
              leading: const Icon(Iconsax.tag),
              title: const Text('Tags'),
              onTap: () => Navigator.of(context).pop('tags'),
            ),
          ListTile(
            leading:
                Icon(Iconsax.trash, color: Theme.of(context).colorScheme.error),
            title: Text('Delete',
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => Navigator.of(context).pop('delete'),
          ),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  final drive = ref.read(driveControllerProvider.notifier);
  switch (action) {
    case 'download':
      await deliverFile(context, ref, item);
    case 'rename':
      final name = await promptText(context,
          title: 'Rename',
          confirm: 'Rename',
          initial: item.name,
          validate: item.isFolder
              ? validateFolderName
              : (v) => v.trim().isEmpty ? 'Enter a name.' : null);
      if (name == null || !context.mounted) return;
      await runDriveAction(context, () => drive.rename(item, name));
    case 'move':
      final target = await pickFolder(context, ref, exclude: [item]);
      if (target == null || !context.mounted) return;
      await runDriveAction(context, () => drive.move([item], target.id));
    case 'tags':
      final tags = await promptTags(context, item);
      if (tags == null || !context.mounted) return;
      await runDriveAction(context, () => drive.setTags(item, tags));
    case 'delete':
      if (!await confirmDelete(context, [item]) || !context.mounted) return;
      await runDriveAction(context, () => drive.delete([item]));
  }
}

/// A file or folder row on the phone layout.
class MobileDriveRow extends ConsumerWidget {
  const MobileDriveRow({super.key, required this.item, this.onOpenFolder});

  final DriveItem item;
  final VoidCallback? onOpenFolder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final download = ref.watch(downloadsProvider.select((d) => d[item.id]));
    final running = download?.status == DownloadStatus.running;
    final subtitle = item.isFolder
        ? (item.pinned ? 'Folder · on this device' : 'Folder')
        : [
            '${formatBytes(item.size)} · ${formatDate(item.modified)}',
            if (item.tags.isNotEmpty) item.tags.map((t) => '#$t').join(' '),
          ].join(' · ');
    return GestureDetector(
      onLongPress: () => showItemActions(context, ref, item),
      child: IconBadgeRow(
        icon: item.isFolder ? Iconsax.folder_2 : uploadFileIcon(item.name),
        title: item.name,
        subtitle: running
            ? 'Downloading ${(download!.progress * 100).round()}%'
            : subtitle,
        trailing: running
            ? IconButton(
                tooltip: 'Cancel download',
                onPressed: () =>
                    ref.read(downloadsProvider.notifier).cancel(item.id),
                icon: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: download!.progress > 0 ? download.progress : null,
                  ),
                ),
              )
            : IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'More',
                onPressed: () => showItemActions(context, ref, item),
                icon: Icon(Icons.more_vert,
                    size: 20, color: scheme.onSurfaceVariant),
              ),
        onTap: item.isFolder
            ? onOpenFolder
            : () => deliverFile(context, ref, item),
      ),
    );
  }
}
