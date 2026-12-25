import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';
import 'package:sanndrive/shared/services/telegram/tg_errors.dart';

void main() {
  String msg(String code, [int status = 400]) =>
      describeAuthError(TgError(status, code));

  test('login errors become plain-language messages', () {
    expect(msg('PHONE_NUMBER_INVALID'), contains('country code'));
    expect(msg('PHONE_CODE_INVALID'), contains('code isn\'t right'));
    expect(msg('PHONE_CODE_EXPIRED'), contains('expired'));
    expect(msg('PASSWORD_HASH_INVALID'), 'Wrong password. Try again.');
    expect(msg('PHONE_NUMBER_BANNED'), contains('banned'));
    expect(msg('EMAIL_CODE_INVALID'), contains('email code'));
    expect(msg('API_ID_INVALID'), contains('credentials'));
    expect(msg('UPDATE_APP_TO_LOGIN'), contains('newer version'));
  });

  test('flood waits tell how long to wait', () {
    expect(describeAuthError(const FloodWaitException(45)),
        contains('45 seconds'));
    expect(msg('Too Many Requests: retry after 7200', 429), contains('2 h'));
    expect(msg('FLOOD_WAIT_120', 420), contains('2 minutes'));
  });

  test('unknown errors keep Telegram\'s text; others stay generic', () {
    expect(msg('SOMETHING_ODD'), 'Telegram said: SOMETHING_ODD');
    expect(describeAuthError(StateError('x')), contains('connection'));
  });

  test('formatWait rounds to readable units', () {
    expect(formatWait(1), '1 second');
    expect(formatWait(59), '59 seconds');
    expect(formatWait(61), '2 minutes');
    expect(formatWait(3600), '1 h');
    expect(formatWait(3900), '1 h 5 min');
  });
}
