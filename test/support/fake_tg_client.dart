import 'dart:async';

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
  Future<List<SavedFile>> listSavedFiles() async => const [];

  @override
  Stream<SavedMessagesChange> get savedMessagesChanges => const Stream.empty();

  @override
  Stream<UploadEvent> uploadFile(String path, {required String caption}) =>
      const Stream.empty();

  @override
  Stream<DownloadEvent> downloadFile(int messageId) => const Stream.empty();

  @override
  Future<SavedFile> editCaption(int messageId, String caption) =>
      throw UnimplementedError();

  @override
  Future<void> deleteMessages(List<int> messageIds) async {}

  @override
  void dispose() => _states.close();
}
