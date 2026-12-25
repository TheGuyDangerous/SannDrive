import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/controllers/auth_controller.dart';
import '../../shared/controllers/setup_controller.dart';
import '../../shared/services/telegram/credentials.dart';

/// Describes which api_id / api_hash this build is using.
String describeCredentialsSource(SetupState setup) => switch (setup.source) {
      CredentialsSource.builtIn => 'Built into this build',
      CredentialsSource.custom =>
        'Custom (api_id ${setup.credentials?.apiId ?? '?'})',
      null => 'None',
    };

/// The advanced override: use your own Telegram app credentials instead of
/// the ones compiled into the build. [signedIn] means applying them signs
/// the current account out first.
Future<void> showAppCredentialsDialog(BuildContext context,
    {required bool signedIn}) {
  return showDialog<void>(
    context: context,
    builder: (_) => AppCredentialsDialog(signedIn: signedIn),
  );
}

class AppCredentialsDialog extends ConsumerStatefulWidget {
  const AppCredentialsDialog({super.key, required this.signedIn});

  final bool signedIn;

  @override
  ConsumerState<AppCredentialsDialog> createState() =>
      _AppCredentialsDialogState();
}

class _AppCredentialsDialogState extends ConsumerState<AppCredentialsDialog> {
  final _apiId = TextEditingController();
  final _apiHash = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _apiId.dispose();
    _apiHash.dispose();
    super.dispose();
  }

  Future<bool> _signOutFirst() async {
    if (!widget.signedIn) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out to switch?'),
        content: const Text(
            'Telegram sessions belong to the app credentials they were made '
            'with, so SannDrive signs you out on this device first. Your '
            'files stay in Telegram.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sign out and switch'),
          ),
        ],
      ),
    );
    if (ok != true) return false;
    final signedOut =
        await ref.read(authControllerProvider.notifier).logOutAndWait();
    if (!signedOut && mounted) {
      setState(() => _error = 'Couldn\'t sign out. Check your connection.');
    }
    return signedOut;
  }

  Future<void> _apply(Future<void> Function(SetupController) change) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    if (!await _signOutFirst()) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    await change(ref.read(setupControllerProvider.notifier));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    final creds = credentialsFrom(_apiId.text, _apiHash.text);
    if (creds == null) {
      setState(() => _error = parseApiId(_apiId.text) == null
          ? 'api_id should be a positive number.'
          : 'api_hash should be the 32-character hex key.');
      return;
    }
    await _apply((setup) => setup.saveCustomCredentials(creds));
  }

  @override
  Widget build(BuildContext context) {
    final setup = ref.watch(setupControllerProvider);
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('App credentials'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Telegram identifies every app by an api_id and api_hash. '
                'Official SannDrive builds include them, so you never need '
                'this. Developers can use their own pair from '
                'my.telegram.org → API development tools.',
                style: TextStyle(
                    fontSize: 13, height: 1.45, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Text('In use: ${describeCredentialsSource(setup)}',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('api-id-field'),
                controller: _apiId,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'api_id'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('api-hash-field'),
                controller: _apiHash,
                onSubmitted: (_) => _saving ? null : _save(),
                decoration: const InputDecoration(labelText: 'api_hash'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style: TextStyle(color: scheme.error, fontSize: 13)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (setup.source == CredentialsSource.custom && setup.hasBuiltIn)
          TextButton(
            onPressed: _saving
                ? null
                : () => _apply((setup) => setup.clearCustomCredentials()),
            child: const Text('Use built-in'),
          ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
