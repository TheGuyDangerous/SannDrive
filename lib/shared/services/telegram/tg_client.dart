/// An error returned by TDLib (`{"@type": "error", "code": ..., "message": ...}`).
class TgError implements Exception {
  final int code;
  final String message;

  const TgError(this.code, this.message);

  @override
  String toString() => message;
}

/// Telegram asked the client to wait before repeating a request.
class FloodWaitException implements Exception {
  final int seconds;
  const FloodWaitException(this.seconds);

  @override
  String toString() => 'FLOOD_WAIT ($seconds s)';
}

/// How Telegram delivered (or will deliver) a login code.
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

  /// Expected code length, 0 when unknown.
  final int length;

  /// Extra detail for some kinds: the first letter or word of an SMS word or
  /// phrase, the caller-number prefix of a missed call, or the Fragment URL.
  final String hint;

  const AuthCodeType(this.kind, {this.length = 0, this.hint = ''});

  /// Whether the code is digits (as opposed to a word or phrase from an SMS).
  bool get numeric =>
      kind != AuthCodeKind.smsWord && kind != AuthCodeKind.smsPhrase;
}

class AuthCodeInfo {
  final String phoneNumber;
  final AuthCodeType type;

  /// How a resent code would arrive; null when it can't be resent.
  final AuthCodeType? nextType;

  /// Seconds before [nextType] may be requested.
  final int timeoutSeconds;

  const AuthCodeInfo({
    required this.phoneNumber,
    required this.type,
    this.nextType,
    this.timeoutSeconds = 0,
  });
}

/// Where the login stands, mirroring TDLib's `AuthorizationState`.
sealed class TgAuthState {
  const TgAuthState();
}

/// TDLib is starting, opening its database or reconnecting after a logout.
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

/// The account has two-step verification (a cloud password).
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

/// Telegram requires a login email address for this account.
final class AuthWaitEmail extends TgAuthState {
  const AuthWaitEmail();
}

/// A code was sent to the login email address.
final class AuthWaitEmailCode extends TgAuthState {
  final String emailPattern;
  final int length;

  const AuthWaitEmailCode({this.emailPattern = '', this.length = 0});
}

enum AuthUnsupportedReason {
  /// The number has no Telegram account yet.
  registration,

  /// Telegram requires buying Premium before this number can log in.
  premiumPurchase,

  /// Telegram expects a QR-code confirmation from another device.
  otherDevice,
}

/// A login step SannDrive doesn't handle; the user can enter another number.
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

/// TDLib could not be started (for example the system keychain refused to
/// hand out the database key). [TgClient.start] can be retried.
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

  /// The phone number with a leading plus, as Telegram stores it without one.
  String get formattedPhone {
    if (phoneNumber.isEmpty) return '';
    return phoneNumber.startsWith('+') ? phoneNumber : '+$phoneNumber';
  }
}

/// What kind of Telegram message a [SavedFile] came from.
enum SavedFileKind {
  document,
  photo,
  video,
  audio,
  voiceNote,
  videoNote,
  animation,
}

/// A file kept in the account's Saved Messages.
class SavedFile {
  final int messageId;

  /// TDLib's file id (valid for the current TDLib database).
  final int fileId;

  /// The name the file was uploaded with (may be empty for photos).
  final String fileName;
  final String mimeType;
  final int size;
  final DateTime date;

  /// The raw caption text.
  final String caption;
  final SavedFileKind kind;

  /// Where TDLib already has the whole file locally, if it does.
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

/// A change to Saved Messages made elsewhere (another device or Telegram
/// app), delivered live while signed in.
sealed class SavedMessagesChange {
  const SavedMessagesChange();
}

/// A file message appeared or its caption changed.
final class SavedFileChanged extends SavedMessagesChange {
  final SavedFile file;
  const SavedFileChanged(this.file);
}

/// Messages were deleted for good.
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

/// The file is in Saved Messages as [file].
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

/// The whole file is on disk at [path] (inside TDLib's files directory).
final class DownloadDone extends DownloadEvent {
  final String path;
  const DownloadDone(this.path);
}

/// Everything SannDrive needs from a Telegram account.
abstract interface class TgClient {
  TgAuthState get authState;

  /// Emits every change of [authState].
  Stream<TgAuthState> get authStates;

  /// Starts TDLib (idempotent). After [AuthFailed] it tries again.
  Future<void> start();

  Future<void> setPhoneNumber(String phoneNumber);
  Future<void> resendCode();
  Future<void> checkCode(String code);
  Future<void> checkPassword(String password);
  Future<void> setEmailAddress(String email);
  Future<void> checkEmailCode(String code);

  /// Logs out; TDLib wipes its local data and the client returns to
  /// [AuthWaitPhone].
  Future<void> logOut();

  Future<TgUser> getMe();

  /// Every file-like message in Saved Messages (documents, photos, videos,
  /// audio, voice and video notes, animations). Other chats are never read.
  Future<List<SavedFile>> listSavedFiles();

  /// Live changes to Saved Messages while signed in.
  Stream<SavedMessagesChange> get savedMessagesChanges;

  /// Sends [path] to Saved Messages as a document with [caption]. Cancelling
  /// the subscription cancels the upload.
  Stream<UploadEvent> uploadFile(String path, {required String caption});

  /// Downloads the file of [messageId]. Cancelling the subscription cancels
  /// the download.
  Stream<DownloadEvent> downloadFile(int messageId);

  /// Replaces the caption of a Saved Messages file and returns it updated.
  Future<SavedFile> editCaption(int messageId, String caption);

  /// Deletes messages from Saved Messages (on every device).
  Future<void> deleteMessages(List<int> messageIds);

  void dispose();
}
