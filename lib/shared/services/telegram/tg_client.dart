import '../../models/drive_item.dart';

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

  Stream<double> upload(String path, {String? caption});

  Future<List<DriveItem>> fetchDriveItems();

  void dispose();
}
