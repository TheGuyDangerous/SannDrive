import 'dart:async';

import 'package:sanndrive/shared/models/drive_item.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';

/// A [TgClient] that does nothing; tests override what they need.
class FakeTgClient implements TgClient {
  final _states = StreamController<TgAuthState>.broadcast();
  TgAuthState _state = const AuthStarting();

  void emit(TgAuthState state) {
    _state = state;
    _states.add(state);
  }

  @override
  TgAuthState get authState => _state;

  @override
  Stream<TgAuthState> get authStates => _states.stream;

  @override
  Future<void> start() async {}

  @override
  Future<void> setPhoneNumber(String phoneNumber) async {}

  @override
  Future<void> resendCode() async {}

  @override
  Future<void> checkCode(String code) async {}

  @override
  Future<void> checkPassword(String password) async {}

  @override
  Future<void> setEmailAddress(String email) async {}

  @override
  Future<void> checkEmailCode(String code) async {}

  @override
  Future<void> logOut() async {}

  @override
  Future<TgUser> getMe() async => const TgUser(id: 1, firstName: 'Test');

  @override
  Stream<double> upload(String path, {String? caption}) => const Stream.empty();

  @override
  Future<List<DriveItem>> fetchDriveItems() async => const [];

  @override
  void dispose() => _states.close();
}
