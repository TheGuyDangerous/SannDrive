import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../shared/controllers/auth_controller.dart';
import '../../shared/controllers/drive_controller.dart';
import '../../shared/controllers/setup_controller.dart';
import '../../shared/core/env.dart';
import '../../shared/models/drive_item.dart';
import '../../shared/services/upload/upload_queue.dart';
import '../../theme/app_theme.dart';
import '../common/app_credentials_dialog.dart';
import '../common/brand_mark.dart';
import '../common/drive_actions.dart';
import '../common/empty_state.dart';
import '../common/section_card.dart';
import '../common/upload_feedback.dart';
import 'drive_item_row.dart';
import 'storage_page.dart';
import 'upload_section.dart';

class MobileHome extends ConsumerStatefulWidget {
  const MobileHome({super.key});

  @override
  ConsumerState<MobileHome> createState() => _MobileHomeState();
}

class _MobileHomeState extends ConsumerState<MobileHome> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: AppSpace.page,
        title: Row(
          children: [
            const BrandMark(size: 30),
            const SizedBox(width: 10),
            Text(Env.appName, style: AppText.wordmark(context)),
          ],
        ),
      ),
      body: IndexedStack(
        index: _tab,
        children: const [
          _DriveTab(),
          _PhotosTab(),
          _RecentTab(),
          _SettingsTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Iconsax.folder_2), label: 'My Drive'),
          NavigationDestination(icon: Icon(Iconsax.gallery), label: 'Photos'),
          NavigationDestination(icon: Icon(Iconsax.clock), label: 'Recent'),
          NavigationDestination(
              icon: Icon(Iconsax.setting_2), label: 'Settings'),
        ],
      ),
    );
  }
}

class _TabScaffold extends StatelessWidget {
  const _TabScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.page, AppSpace.base, AppSpace.page, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppText.screenTitle(context)),
          const SizedBox(height: AppSpace.base),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _DriveTab extends ConsumerStatefulWidget {
  const _DriveTab();

  @override
  ConsumerState<_DriveTab> createState() => _DriveTabState();
}

class _DriveTabState extends ConsumerState<_DriveTab> {
  String? _pickError;
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  DriveController get _drive => ref.read(driveControllerProvider.notifier);

  Future<void> _pickAndUpload() async {
    setState(() => _pickError = null);
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (result == null) return;
      final paths = [
        for (final f in result.files)
          if (f.path != null) f.path!
      ];
      if (paths.isEmpty) return;
      ref.read(uploadQueueProvider.notifier).addFiles(paths,
          parentId: ref.read(driveControllerProvider).folderId);
    } catch (_) {
      setState(() => _pickError = 'Couldn\'t open the file picker. Try again.');
    }
  }

  Future<void> _createFolder() async {
    final name = await promptText(context,
        title: 'New folder', confirm: 'Create', validate: validateFolderName);
    if (name == null || !mounted) return;
    await runDriveAction(context, () => _drive.createFolder(name));
  }

  void _navigateTo(int index) {
    _drive.navigateTo(index);
    _searchCtrl.clear();
  }

  Widget _breadcrumb(BuildContext context, DriveState drive) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Back',
          onPressed: () {
            _drive.up();
            _searchCtrl.clear();
          },
          icon: const Icon(Iconsax.arrow_left_2, size: 18),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Row(
              children: [
                for (var i = 0; i < drive.stack.length; i++) ...[
                  if (i > 0)
                    Icon(Icons.chevron_right,
                        size: 15, color: scheme.onSurfaceVariant),
                  TextButton(
                    onPressed: () => _navigateTo(i),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 32),
                      foregroundColor: i == drive.stack.length - 1
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                      textStyle: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    child: Text(drive.stack[i].name),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sortButton(BuildContext context, DriveState drive) {
    const labels = ['Name', 'Size', 'Modified'];
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<DriveSortField>(
      tooltip: 'Sort',
      onSelected: (f) => _drive.setSort(f),
      itemBuilder: (_) => [
        for (final f in DriveSortField.values)
          PopupMenuItem(
            value: f,
            height: 40,
            child: Row(
              children: [
                Icon(
                  f == drive.sortField
                      ? (drive.sortAsc
                          ? Icons.arrow_upward
                          : Icons.arrow_downward)
                      : Icons.sort,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Text(labels[f.index], style: const TextStyle(fontSize: 13.5)),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Iconsax.sort, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              labels[drive.sortField.index],
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _itemRow(BuildContext context, DriveItem item) => MobileDriveRow(
        item: item,
        onOpenFolder: () {
          _drive.open(item.id);
          _searchCtrl.clear();
        },
      );

  @override
  Widget build(BuildContext context) {
    final drive = ref.watch(driveControllerProvider);
    final tasks = ref.watch(uploadQueueProvider);
    final items = drive.visible;
    return _TabScaffold(
      title: 'My Drive',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: _drive.setQuery,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Search your drive',
                    prefixIcon:
                        Icon(Iconsax.search_normal_1, size: 18),
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.half),
              IconButton(
                tooltip: 'New folder',
                onPressed: _createFolder,
                icon: const Icon(Iconsax.folder_add, size: 18),
              ),
              IconButton.filledTonal(
                tooltip: 'Upload files',
                onPressed: _pickAndUpload,
                icon: const Icon(Iconsax.document_upload, size: 18),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.half),
          Row(
            children: [
              Expanded(
                child: drive.stack.length > 1 && !drive.searching
                    ? _breadcrumb(context, drive)
                    : const SizedBox.shrink(),
              ),
              _sortButton(context, drive),
            ],
          ),
          const SizedBox(height: AppSpace.half),
          Expanded(
            child: drive.loading
                ? const Align(
                    alignment: Alignment.topCenter, child: ShimmerTiles())
                : RefreshIndicator(
                    onRefresh: _drive.sync,
                    child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: AppSpace.section),
                    children: [
                      if (drive.activity != null || drive.syncError != null)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: AppSpace.half),
                          child: Text(
                            drive.activity ?? drive.syncError!,
                            style: TextStyle(
                                fontSize: 12.5,
                                color: drive.activity != null
                                    ? Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant
                                    : Theme.of(context).colorScheme.error),
                          ),
                        ),
                      if (_pickError != null) ...[
                        InlineError(
                            message: _pickError!, onRetry: _pickAndUpload),
                        const SizedBox(height: AppSpace.base),
                      ],
                      if (tasks.isNotEmpty) ...[
                        const UploadSection(),
                        const SizedBox(height: AppSpace.base),
                      ],
                      if (items.isEmpty)
                        Padding(
                          padding:
                              const EdgeInsets.only(top: AppSpace.section),
                          child: EmptyState(
                            title: drive.searching
                                ? 'No matches'
                                : (drive.stack.length > 1
                                    ? 'This folder is empty'
                                    : 'Your drive is empty'),
                            subtitle: drive.searching
                                ? 'Nothing in your drive matches "${drive.query.trim()}".'
                                : 'Upload a file to keep it in your Telegram cloud.',
                            action: drive.searching
                                ? null
                                : FilledButton.tonalIcon(
                                    onPressed: _pickAndUpload,
                                    icon: const Icon(Iconsax.document_upload,
                                        size: 18),
                                    label: const Text('Upload a file'),
                                  ),
                          ),
                        )
                      else
                        SectionCard(
                          padding: const EdgeInsets.symmetric(
                              vertical: AppSpace.half),
                          child: Column(
                            children: [
                              for (final item in items) _itemRow(context, item)
                            ],
                          ),
                        ),
                    ],
                  ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _FileListTab extends ConsumerWidget {
  const _FileListTab({
    required this.title,
    required this.select,
    required this.emptyTitle,
    required this.emptySubtitle,
  });

  final String title;
  final List<DriveItem> Function(DriveState) select;
  final String emptyTitle;
  final String emptySubtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drive = ref.watch(driveControllerProvider);
    final items = select(drive);
    return _TabScaffold(
      title: title,
      child: items.isEmpty
          ? EmptyState(title: emptyTitle, subtitle: emptySubtitle)
          : RefreshIndicator(
              onRefresh: ref.read(driveControllerProvider.notifier).sync,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: AppSpace.section),
                children: [
                  SectionCard(
                    padding:
                        const EdgeInsets.symmetric(vertical: AppSpace.half),
                    child: Column(children: [
                      for (final item in items) MobileDriveRow(item: item)
                    ]),
                  ),
                ],
              ),
            ),
    );
  }
}

class _PhotosTab extends StatelessWidget {
  const _PhotosTab();

  @override
  Widget build(BuildContext context) {
    return _FileListTab(
      title: 'Photos',
      select: (d) => d.media,
      emptyTitle: 'No photos yet',
      emptySubtitle: 'Photos and videos you upload will show up here.',
    );
  }
}

class _RecentTab extends StatelessWidget {
  const _RecentTab();

  @override
  Widget build(BuildContext context) {
    return _FileListTab(
      title: 'Recent',
      select: (d) => d.recent,
      emptyTitle: 'No recent files',
      emptySubtitle: 'Files you add to your drive will appear here.',
    );
  }
}

class _SettingsTab extends ConsumerWidget {
  const _SettingsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    final setup = ref.watch(setupControllerProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return _TabScaffold(
      title: 'Settings',
      child: ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.section),
        children: [
          SectionCard(
            icon: Iconsax.user,
            title: 'Account',
            padding: const EdgeInsets.only(bottom: AppSpace.half),
            child: IconBadgeRow(
              icon: Iconsax.profile_circle,
              title: user?.displayName ?? 'Telegram account',
              subtitle: user == null
                  ? 'Signed in with Telegram'
                  : '${user.formattedPhone}${user.isPremium ? ' · Premium' : ''}',
            ),
          ),
          const SizedBox(height: AppSpace.base),
          const SectionCard(
            icon: Iconsax.info_circle,
            title: 'About',
            padding: EdgeInsets.only(bottom: AppSpace.half),
            child: IconBadgeRow(
              icon: Iconsax.cloud,
              title: Env.appName,
              subtitle: 'Version ${Env.appVersion} · ${Env.tagline}',
            ),
          ),
          const SizedBox(height: AppSpace.base),
          SectionCard(
            icon: Iconsax.driver,
            title: 'Storage',
            padding: const EdgeInsets.only(bottom: AppSpace.half),
            child: IconBadgeRow(
              icon: Iconsax.folder_cloud,
              title: 'Storage & limits',
              subtitle:
                  'Up to 2 GB per file · how SannDrive keeps your account safe',
              trailing: Icon(Icons.chevron_right, size: 20, color: muted),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const MobileStoragePage()),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.base),
          SectionCard(
            icon: Iconsax.code,
            title: 'Advanced',
            padding: const EdgeInsets.only(bottom: AppSpace.half),
            child: IconBadgeRow(
              icon: Iconsax.key,
              title: 'App credentials',
              subtitle: describeCredentialsSource(setup),
              trailing: Icon(Icons.chevron_right, size: 20, color: muted),
              onTap: () => showAppCredentialsDialog(context, signedIn: true),
            ),
          ),
          const SizedBox(height: AppSpace.base),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.half),
            child: IconBadgeRow(
              icon: Iconsax.logout,
              title: 'Sign out',
              subtitle: user?.formattedPhone,
              onTap: () => ref.read(authControllerProvider.notifier).logOut(),
            ),
          ),
        ],
      ),
    );
  }
}
