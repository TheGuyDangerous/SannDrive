import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../shared/controllers/auth_controller.dart';
import '../../shared/controllers/setup_controller.dart';
import '../../shared/core/env.dart';
import '../common/app_credentials_dialog.dart';

Future<void> showDesktopSettings(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const DesktopSettingsDialog(),
    );

/// Account, app credentials (advanced) and sign-out for the desktop layout.
class DesktopSettingsDialog extends ConsumerWidget {
  const DesktopSettingsDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    final setup = ref.watch(setupControllerProvider);
    final scheme = Theme.of(context).colorScheme;

    Widget row(IconData icon, String title, String subtitle,
            {VoidCallback? onTap, Widget? trailing}) =>
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: scheme.onSurfaceVariant),
          title: Text(title),
          subtitle: subtitle.isEmpty ? null : Text(subtitle),
          trailing: trailing,
          onTap: onTap,
        );

    return AlertDialog(
      title: const Text('Settings'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row(
              Iconsax.profile_circle,
              user?.displayName ?? 'Telegram account',
              user == null
                  ? ''
                  : '${user.formattedPhone}${user.isPremium ? ' · Premium' : ''}',
            ),
            row(Iconsax.cloud, Env.appName,
                'Version ${Env.appVersion} · ${Env.tagline}'),
            row(
              Iconsax.key,
              'App credentials (advanced)',
              describeCredentialsSource(setup),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showAppCredentialsDialog(context, signedIn: true),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            ref.read(authControllerProvider.notifier).logOut();
          },
          child: const Text('Sign out'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
