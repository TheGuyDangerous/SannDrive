import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/telegram/credentials.dart';
import '../services/telegram/td_transport.dart';
import '../services/telegram/td_transport_loader.dart';

enum SetupStage {
  loading,

  /// Neither the build nor the user supplied api_id / api_hash.
  noCredentials,

  /// The TDLib native library isn't bundled in this build.
  engineUnavailable,

  ready,
}

class SetupState {
  final SetupStage stage;
  final TgCredentials? credentials;
  final CredentialsSource? source;

  /// Whether the build itself carries credentials (the custom override can
  /// then be removed to fall back to them).
  final bool hasBuiltIn;

  const SetupState({
    this.stage = SetupStage.loading,
    this.credentials,
    this.source,
    this.hasBuiltIn = false,
  });
}

/// The process-wide TDLib transport; null when TDLib isn't available.
final tdTransportProvider = Provider<TdTransport?>((ref) => openTdTransport());

final credentialsStoreProvider =
    Provider<CredentialsStore>((ref) => CredentialsStore());

/// Credentials compiled into this build (overridden in tests).
final builtInCredentialsProvider =
    Provider<TgCredentials?>((ref) => builtInCredentials());

final setupControllerProvider =
    StateNotifierProvider<SetupController, SetupState>((ref) {
  return SetupController(
    ref.watch(credentialsStoreProvider),
    builtIn: ref.watch(builtInCredentialsProvider),
    engineAvailable: ref.watch(tdTransportProvider) != null,
  );
});

/// Decides whether the app can talk to Telegram at all, and with which
/// application credentials.
class SetupController extends StateNotifier<SetupState> {
  SetupController(
    this._store, {
    TgCredentials? builtIn,
    bool engineAvailable = true,
  })  : _builtIn = builtIn,
        _engineAvailable = engineAvailable,
        super(SetupState(hasBuiltIn: builtIn != null)) {
    _load();
  }

  final CredentialsStore _store;
  final TgCredentials? _builtIn;
  final bool _engineAvailable;

  Future<void> _load() async {
    final custom = await _store.load();
    if (!mounted) return;
    _apply(custom);
  }

  void _apply(TgCredentials? custom) {
    final creds = custom ?? _builtIn;
    final source = custom != null
        ? CredentialsSource.custom
        : (_builtIn != null ? CredentialsSource.builtIn : null);
    final SetupStage stage;
    if (creds == null) {
      stage = SetupStage.noCredentials;
    } else if (!_engineAvailable) {
      stage = SetupStage.engineUnavailable;
    } else {
      stage = SetupStage.ready;
    }
    state = SetupState(
      stage: stage,
      credentials: creds,
      source: source,
      hasBuiltIn: _builtIn != null,
    );
  }

  /// Uses the developer's own api_id / api_hash instead of the built-in ones.
  Future<void> saveCustomCredentials(TgCredentials creds) async {
    await _store.save(creds);
    if (!mounted) return;
    _apply(creds);
  }

  /// Drops the custom override and goes back to the built-in credentials.
  Future<void> clearCustomCredentials() async {
    await _store.clear();
    if (!mounted) return;
    _apply(null);
  }
}
