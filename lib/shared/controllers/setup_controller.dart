import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/telegram/credentials.dart';
import '../services/telegram/td_transport.dart';
import '../services/telegram/td_transport_loader.dart';

enum SetupStage {
  loading,

  noCredentials,

  engineUnavailable,

  ready,
}

class SetupState {
  final SetupStage stage;
  final TgCredentials? credentials;
  final CredentialsSource? source;

  final bool hasBuiltIn;

  const SetupState({
    this.stage = SetupStage.loading,
    this.credentials,
    this.source,
    this.hasBuiltIn = false,
  });
}

final tdTransportProvider = Provider<TdTransport?>((ref) => openTdTransport());

final credentialsStoreProvider =
    Provider<CredentialsStore>((ref) => CredentialsStore());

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

  Future<void> saveCustomCredentials(TgCredentials creds) async {
    await _store.save(creds);
    if (!mounted) return;
    _apply(creds);
  }

  Future<void> clearCustomCredentials() async {
    await _store.clear();
    if (!mounted) return;
    _apply(null);
  }
}
