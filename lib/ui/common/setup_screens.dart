import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_credentials_dialog.dart';
import 'auth_shell.dart';

class _SetupMessage extends StatelessWidget {
  const _SetupMessage({
    required this.title,
    required this.body,
    this.details,
    this.action,
  });

  final String title;
  final String body;
  final String? details;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title,
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(body,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13.5, height: 1.5, color: scheme.onSurfaceVariant)),
        if (details != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(details!,
                style: const TextStyle(
                    fontFamily: 'monospace', fontSize: 12, height: 1.5)),
          ),
        ],
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    );
  }
}

/// Shown by builds compiled without TG_API_ID / TG_API_HASH.
class NoCredentialsScreen extends StatelessWidget {
  const NoCredentialsScreen({super.key, this.forWeb = kIsWeb});

  /// The web app: visitors can't download another build, they wait for the
  /// site to be redeployed with credentials.
  final bool forWeb;

  @override
  Widget build(BuildContext context) {
    return AuthShell(
      child: Builder(
        builder: (context) => _SetupMessage(
          title: 'This build has no Telegram app credentials',
          body: forWeb
              ? 'SannDrive needs the app\'s Telegram api_id and api_hash to '
                  'connect, and this version of the web app was built '
                  'without them. Your account is fine; sign-in opens here '
                  'once a build with credentials is published.'
              : 'SannDrive needs the app\'s Telegram api_id and api_hash to '
                  'connect, and this build was compiled without them. '
                  'Official releases include them, so download one of those '
                  'to sign in.',
          details: 'Building it yourself? Pass them at build time:\n'
              'flutter build ${forWeb ? 'web' : '<target>'} \\\n'
              '  --dart-define=TG_API_ID=<id> \\\n'
              '  --dart-define=TG_API_HASH=<hash>',
          action: TextButton(
            onPressed: () => showAppCredentialsDialog(context, signedIn: false),
            child: const Text('Advanced: use your own api_id / api_hash'),
          ),
        ),
      ),
    );
  }
}

/// Shown when the TDLib native library isn't bundled for this platform, or
/// on the web when the browser can't run tdweb.
class EngineUnavailableScreen extends StatelessWidget {
  const EngineUnavailableScreen({super.key, this.forWeb = kIsWeb});

  final bool forWeb;

  @override
  Widget build(BuildContext context) {
    if (forWeb) {
      return const AuthShell(
        child: _SetupMessage(
          title: 'This browser can\'t run Telegram',
          body: 'SannDrive runs TDLib, Telegram\'s own library, inside the '
              'page. That needs WebAssembly, web workers and IndexedDB. Try '
              'an up-to-date Safari, Chrome, Firefox or Edge, outside private '
              'browsing.',
        ),
      );
    }
    return const AuthShell(
      child: _SetupMessage(
        title: 'Telegram engine missing',
        body: 'This build of SannDrive doesn\'t include TDLib, the library it '
            'uses to talk to Telegram, for this platform. Install an '
            'official release for your device.',
      ),
    );
  }
}
