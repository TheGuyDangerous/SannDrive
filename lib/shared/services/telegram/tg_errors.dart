import 'tg_client.dart';
import 'tdlib_client.dart' show floodWaitSeconds;

/// "45 seconds", "3 minutes", "2 h 5 min".
String formatWait(int seconds) {
  if (seconds < 60) return '$seconds second${seconds == 1 ? '' : 's'}';
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return '$minutes minute${minutes == 1 ? '' : 's'}';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours h' : '$hours h $rest min';
}

/// A message for the login screens; never shows raw TDLib text for the
/// errors people actually hit.
String describeAuthError(Object error) {
  if (error is FloodWaitException) {
    return 'Too many attempts. Telegram asks you to wait '
        '${formatWait(error.seconds)} before trying again.';
  }
  if (error is! TgError) {
    return 'Something went wrong. Check your connection and try again.';
  }
  final wait = floodWaitSeconds(error.code, error.message);
  if (wait != null) return describeAuthError(FloodWaitException(wait));

  final m = error.message.toUpperCase();
  bool has(String code) => m.contains(code);
  if (has('PHONE_NUMBER_INVALID')) {
    return 'That phone number doesn\'t look right. Include the country code, '
        'for example +91 98765 43210.';
  }
  if (has('PHONE_NUMBER_BANNED')) {
    return 'Telegram has banned this phone number.';
  }
  if (has('PHONE_NUMBER_FLOOD')) {
    return 'This number asked for too many codes. Try again later.';
  }
  if (has('PHONE_CODE_INVALID') || has('PHONE_CODE_EMPTY')) {
    return 'That code isn\'t right. Check it and try again.';
  }
  if (has('PHONE_CODE_EXPIRED')) {
    return 'This code has expired. Ask for a new one.';
  }
  if (has('PASSWORD_HASH_INVALID')) {
    return 'Wrong password. Try again.';
  }
  if (has('EMAIL_INVALID')) return 'That email address doesn\'t look right.';
  if (has('EMAIL_NOT_ALLOWED')) {
    return 'Telegram doesn\'t accept this email address for login.';
  }
  if (has('EMAIL_CODE_INVALID') || has('CODE_INVALID')) {
    return 'That email code isn\'t right. Check it and try again.';
  }
  if (has('API_ID_INVALID') || has('API_ID_PUBLISHED_FLOOD')) {
    return 'Telegram rejected this app\'s credentials (api_id / api_hash).';
  }
  if (has('UPDATE_APP_TO_LOGIN')) {
    return 'Telegram requires a newer version of SannDrive to log in.';
  }
  if (has('AUTH_RESTART') || has('SEND_CODE_UNAVAILABLE')) {
    return 'Telegram couldn\'t send a code right now. Enter your number again.';
  }
  return 'Telegram said: ${error.message}';
}
