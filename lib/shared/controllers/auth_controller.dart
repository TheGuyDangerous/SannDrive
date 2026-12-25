import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../services/telegram/tdlib_client.dart';
import '../services/telegram/tdlib_environment.dart';
import '../services/telegram/tg_client.dart';
import '../services/telegram/tg_errors.dart';
import '../services/upload/upload_queue.dart';
import 'drive_controller.dart';
import 'setup_controller.dart';

final tdlibEnvironmentProvider =
    Provider<TdlibEnvironment>((ref) => AppTdlibEnvironment());

/// The signed-in (or signing-in) Telegram account. Only available once
/// [setupControllerProvider] is [SetupStage.ready].
final tgClientProvider = Provider<TgClient>((ref) {
  final (stage, creds) = ref
      .watch(setupControllerProvider.select((s) => (s.stage, s.credentials)));
  final transport = ref.watch(tdTransportProvider);
  if (stage != SetupStage.ready || creds == null || transport == null) {
    throw StateError('Telegram is not set up in this build');
  }
  final client = TdlibClient(
    transport: transport,
    credentials: creds,
    environment: ref.watch(tdlibEnvironmentProvider),
  );
  ref.onDispose(client.dispose);
  return client;
});

final authControllerProvider =
    StateNotifierProvider<AuthController, AuthViewState>((ref) {
  return AuthController(
    ref.watch(tgClientProvider),
    onSignedIn: (client) async {
      try {
        final items = await client.fetchDriveItems();
        await ref.read(driveControllerProvider.notifier).importRemote(items);
      } catch (_) {}
    },
    onSignedOut: () async {
      // The next account must not see this one's files or uploads.
      await ref.read(driveIndexProvider).clear();
      ref.invalidate(driveControllerProvider);
      ref.invalidate(uploadQueueProvider);
    },
    clock: ref.watch(clockProvider),
  );
});

/// Keeps digits and a leading plus; null unless it can be a phone number.
String? normalizePhoneNumber(String input) {
  final trimmed = input.trim();
  final digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 7 || digits.length > 15) return null;
  if (RegExp(r'[^\d\s()+\-.]').hasMatch(trimmed)) return null;
  return trimmed.startsWith('+') ? '+$digits' : digits;
}

class AuthViewState {
  final TgAuthState stage;
  final bool busy;
  final String? error;

  /// The number the code was requested for.
  final String phone;

  /// The user went back from the code step to type another number.
  final bool editingPhone;

  /// When a new code may be requested; null when it can't be.
  final DateTime? resendAvailableAt;

  final TgUser? user;

  const AuthViewState({
    this.stage = const AuthStarting(),
    this.busy = false,
    this.error,
    this.phone = '',
    this.editingPhone = false,
    this.resendAvailableAt,
    this.user,
  });

  bool get authenticated => stage is AuthReady;

  AuthViewState copyWith({
    TgAuthState? stage,
    bool? busy,
    String? error,
    bool clearError = false,
    String? phone,
    bool? editingPhone,
    DateTime? resendAvailableAt,
    bool clearResend = false,
    TgUser? user,
    bool clearUser = false,
  }) {
    return AuthViewState(
      stage: stage ?? this.stage,
      busy: busy ?? this.busy,
      error: clearError ? null : (error ?? this.error),
      phone: phone ?? this.phone,
      editingPhone: editingPhone ?? this.editingPhone,
      resendAvailableAt:
          clearResend ? null : (resendAvailableAt ?? this.resendAvailableAt),
      user: clearUser ? null : (user ?? this.user),
    );
  }
}

/// Drives the login screens from TDLib's authorization states.
class AuthController extends StateNotifier<AuthViewState> {
  AuthController(
    this._client, {
    Future<void> Function(TgClient client)? onSignedIn,
    FutureOr<void> Function()? onSignedOut,
    DateTime Function()? clock,
  })  : _onSignedIn = onSignedIn,
        _onSignedOut = onSignedOut,
        _now = clock ?? DateTime.now,
        super(AuthViewState(stage: _client.authState)) {
    _sub = _client.authStates.listen(_onStage);
    _client.start().catchError((Object e) {
      if (mounted) state = state.copyWith(error: describeAuthError(e));
    });
    if (_client.authState is AuthReady) _signedIn();
  }

  final TgClient _client;
  final Future<void> Function(TgClient client)? _onSignedIn;
  final FutureOr<void> Function()? _onSignedOut;
  final DateTime Function() _now;
  late final StreamSubscription<TgAuthState> _sub;

  void _onStage(TgAuthState stage) {
    if (!mounted) return;
    final wasReady = state.stage is AuthReady;
    var next = state.copyWith(
      stage: stage,
      busy: false,
      clearError: true,
      editingPhone: false,
    );
    if (stage is AuthWaitCode) {
      final info = stage.info;
      next = info.nextType == null
          ? next.copyWith(clearResend: true)
          : next.copyWith(
              resendAvailableAt:
                  _now().add(Duration(seconds: info.timeoutSeconds)));
      if (info.phoneNumber.isNotEmpty) {
        next = next.copyWith(phone: info.phoneNumber);
      }
    }
    if (wasReady && stage is! AuthReady) {
      next = next.copyWith(clearUser: true, phone: '');
    }
    state = next;
    if (stage is AuthReady && !wasReady) _signedIn();
    if (wasReady && stage is! AuthReady) _onSignedOut?.call();
  }

  Future<void> _signedIn() async {
    try {
      final me = await _client.getMe();
      if (mounted) state = state.copyWith(user: me);
    } catch (_) {
      // The profile is cosmetic; the drive works without it.
    }
    await _onSignedIn?.call(_client);
  }

  Future<void> submitPhone(String input) async {
    final phone = normalizePhoneNumber(input);
    if (phone == null) {
      state = state.copyWith(
          error: 'Enter your full phone number with the country code, '
              'for example +91 98765 43210.');
      return;
    }
    final ok = await _run(() => _client.setPhoneNumber(phone), phone: phone);
    if (ok && mounted) state = state.copyWith(editingPhone: false);
  }

  /// Back from the code step to enter a different number.
  void editPhone() =>
      state = state.copyWith(editingPhone: true, clearError: true);

  void cancelEditPhone() =>
      state = state.copyWith(editingPhone: false, clearError: true);

  Future<void> resendCode() => _run(_client.resendCode);

  Future<void> submitCode(String code) async {
    final trimmed = code.replaceAll(RegExp(r'\s'), '');
    if (trimmed.isEmpty) return;
    await _run(() => _client.checkCode(trimmed));
  }

  Future<void> submitPassword(String password) async {
    if (password.isEmpty) return;
    await _run(() => _client.checkPassword(password));
  }

  Future<void> submitEmail(String email) async {
    final trimmed = email.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(trimmed)) {
      state = state.copyWith(error: 'That email address doesn\'t look right.');
      return;
    }
    await _run(() => _client.setEmailAddress(trimmed));
  }

  Future<void> submitEmailCode(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    await _run(() => _client.checkEmailCode(trimmed));
  }

  /// Tries to start TDLib again after [AuthFailed].
  Future<void> retry() => _run(_client.start);

  Future<void> logOut() => _run(_client.logOut);

  /// Logs out and waits until Telegram is back at the phone-number step, so
  /// the client can be replaced safely afterwards.
  Future<bool> logOutAndWait(
      {Duration timeout = const Duration(seconds: 30)}) async {
    if (_client.authState is! AuthReady) return true;
    final signedOut = _client.authStates
        .firstWhere((s) => s is AuthWaitPhone)
        .timeout(timeout)
        .then((_) => true, onError: (Object _) => false);
    if (!await _run(_client.logOut)) return false;
    return signedOut;
  }

  Future<bool> _run(Future<void> Function() action, {String? phone}) async {
    state = state.copyWith(busy: true, clearError: true, phone: phone);
    try {
      await action();
      if (mounted) state = state.copyWith(busy: false);
      return true;
    } catch (e) {
      if (mounted) {
        state = state.copyWith(busy: false, error: describeAuthError(e));
      }
      return false;
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
