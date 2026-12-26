class TgError implements Exception {
  final int code;
  final String message;

  const TgError(this.code, this.message);

  @override
  String toString() => message;
}

class FloodWaitException implements Exception {
  final int seconds;
  const FloodWaitException(this.seconds);

  @override
  String toString() => 'FLOOD_WAIT ($seconds s)';
}

enum AuthCodeKind {
  telegramMessage,
  sms,
  smsWord,
  smsPhrase,
  call,
  flashCall,
  missedCall,
  fragment,
  firebase,
  unknown,
}

class AuthCodeType {
  final AuthCodeKind kind;

  final int length;

  final String hint;

  const AuthCodeType(this.kind, {this.length = 0, this.hint = ''});

  bool get numeric =>
      kind != AuthCodeKind.smsWord && kind != AuthCodeKind.smsPhrase;
}

class AuthCodeInfo {
  final String phoneNumber;
  final AuthCodeType type;

  final AuthCodeType? nextType;

  final int timeoutSeconds;

  const AuthCodeInfo({
    required this.phoneNumber,
    required this.type,
    this.nextType,
    this.timeoutSeconds = 0,
  });
}

sealed class TgAuthState {
  const TgAuthState();
}

final class AuthStarting extends TgAuthState {
  const AuthStarting();
}

final class AuthWaitPhone extends TgAuthState {
  const AuthWaitPhone();
}

final class AuthWaitCode extends TgAuthState {
  final AuthCodeInfo info;
  const AuthWaitCode(this.info);
}

final class AuthWaitPassword extends TgAuthState {
  final String hint;
  final bool hasRecoveryEmail;
  final String recoveryEmailPattern;

  const AuthWaitPassword({
    this.hint = '',
    this.hasRecoveryEmail = false,
    this.recoveryEmailPattern = '',
  });
}

final class AuthWaitEmail extends TgAuthState {
  const AuthWaitEmail();
}

final class AuthWaitEmailCode extends TgAuthState {
  final String emailPattern;
  final int length;

  const AuthWaitEmailCode({this.emailPattern = '', this.length = 0});
}

enum AuthUnsupportedReason {
  registration,

  premiumPurchase,

  otherDevice,
}

final class AuthUnsupported extends TgAuthState {
  final AuthUnsupportedReason reason;
  const AuthUnsupported(this.reason);
}

final class AuthReady extends TgAuthState {
  const AuthReady();
}

final class AuthLoggingOut extends TgAuthState {
  const AuthLoggingOut();
}

final class AuthFailed extends TgAuthState {
  final String message;
  const AuthFailed(this.message);
}

class TgUser {
  final int id;
  final String firstName;
  final String lastName;
  final String phoneNumber;
  final bool isPremium;

  const TgUser({
    required this.id,
    this.firstName = '',
    this.lastName = '',
    this.phoneNumber = '',
    this.isPremium = false,
  });

  String get displayName {
    final name = '$firstName $lastName'.trim();
    return name.isEmpty ? 'Telegram user' : name;
  }

  String get initial {
    final name = displayName.trim();
    return name.isEmpty
        ? '?'
        : String.fromCharCode(name.runes.first).toUpperCase();
  }

  String get formattedPhone {
    if (phoneNumber.isEmpty) return '';
    return phoneNumber.startsWith('+') ? phoneNumber : '+$phoneNumber';
  }
}

enum SavedFileKind {
  document,
  photo,
  video,
  audio,
  voiceNote,
  videoNote,
  animation,
}

class SavedFile {
  final int messageId;

  final int fileId;

  final String fileName;
  final String mimeType;
  final int size;
  final DateTime date;

  final String caption;
  final SavedFileKind kind;

  final String? localPath;

  const SavedFile({
    required this.messageId,
    required this.fileId,
    required this.fileName,
    required this.size,
    required this.date,
    this.mimeType = '',
    this.caption = '',
    this.kind = SavedFileKind.document,
    this.localPath,
  });
}

sealed class SavedMessagesChange {
  const SavedMessagesChange();
}

final class SavedFileChanged extends SavedMessagesChange {
  final SavedFile file;
  const SavedFileChanged(this.file);
}

final class SavedMessagesDeleted extends SavedMessagesChange {
  final List<int> messageIds;
  const SavedMessagesDeleted(this.messageIds);
}

sealed class UploadEvent {
  const UploadEvent();
}

final class UploadProgress extends UploadEvent {
  final int sent;
  final int total;
  const UploadProgress(this.sent, this.total);

  double get fraction => total <= 0 ? 0 : (sent / total).clamp(0.0, 1.0);
}

final class UploadDone extends UploadEvent {
  final SavedFile file;
  const UploadDone(this.file);
}

sealed class DownloadEvent {
  const DownloadEvent();
}

final class DownloadProgress extends DownloadEvent {
  final int received;
  final int total;
  const DownloadProgress(this.received, this.total);

  double get fraction => total <= 0 ? 0 : (received / total).clamp(0.0, 1.0);
}

final class DownloadDone extends DownloadEvent {
  final String path;
  const DownloadDone(this.path);
}

abstract interface class TgClient {
  TgAuthState get authState;

  Stream<TgAuthState> get authStates;

  Future<void> start();

  Future<void> setPhoneNumber(String phoneNumber);
  Future<void> resendCode();
  Future<void> checkCode(String code);
  Future<void> checkPassword(String password);
  Future<void> setEmailAddress(String email);
  Future<void> checkEmailCode(String code);

  Future<void> logOut();

  Future<TgUser> getMe();

  Future<List<SavedFile>> listSavedFiles();

  Stream<SavedMessagesChange> get savedMessagesChanges;

  Stream<UploadEvent> uploadFile(String path, {required String caption});

  Stream<DownloadEvent> downloadFile(int messageId);

  Future<SavedFile> editCaption(int messageId, String caption);

  Future<void> deleteMessages(List<int> messageIds);

  void dispose();
}
