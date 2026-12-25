import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/controllers/auth_controller.dart';
import 'package:sanndrive/shared/services/telegram/credentials.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_client.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';

import '../../support/fake_tdlib.dart';
import '../../support/wait.dart';

void main() {
  late FakeTdlib td;
  late TdlibClient client;
  late AuthController auth;
  late int signedIn;
  late int signedOut;
  final now = DateTime(2026, 12, 25, 12);

  setUp(() {
    td = FakeTdlib(password: 'hunter2', passwordHint: 'pet');
    client = TdlibClient(
      transport: td,
      credentials: const TgCredentials(
          apiId: 1, apiHash: '0123456789abcdef0123456789abcdef'),
      environment: FakeTdlibEnvironment(),
    );
    signedIn = 0;
    signedOut = 0;
    auth = AuthController(
      client,
      onSignedIn: (_) async => signedIn++,
      onSignedOut: () => signedOut++,
      clock: () => now,
    );
  });

  tearDown(() {
    auth.dispose();
    client.dispose();
  });

  Future<void> reach<T extends TgAuthState>() =>
      waitUntil(() => auth.state.stage is T);

  test('starts TDLib and follows its states to the phone step', () async {
    expect(auth.state.stage, isA<AuthStarting>());
    await reach<AuthWaitPhone>();
    expect(auth.state.busy, isFalse);
    expect(auth.state.authenticated, isFalse);
  });

  test('an obviously wrong number is rejected before asking Telegram',
      () async {
    await reach<AuthWaitPhone>();
    await auth.submitPhone('12');
    expect(auth.state.error, contains('country code'));
    expect(td.sent('setAuthenticationPhoneNumber'), isEmpty);
  });

  test('full login: code timer, wrong code, password, profile, hooks',
      () async {
    await reach<AuthWaitPhone>();
    await auth.submitPhone(' +1 (555) 000-1111 ');
    expect(td.sent('setAuthenticationPhoneNumber').single['phone_number'],
        '+15550001111');
    await reach<AuthWaitCode>();
    expect(auth.state.phone, '+15550001111');
    expect(auth.state.resendAvailableAt, now.add(const Duration(seconds: 60)));

    await auth.submitCode('99999');
    expect(auth.state.error, 'That code isn\'t right. Check it and try again.');
    expect(auth.state.busy, isFalse);

    await auth.submitCode('12 345');
    await reach<AuthWaitPassword>();
    expect(auth.state.error, isNull);
    expect((auth.state.stage as AuthWaitPassword).hint, 'pet');

    await auth.submitPassword('nope');
    expect(auth.state.error, 'Wrong password. Try again.');
    await auth.submitPassword('hunter2');
    await reach<AuthReady>();
    await waitUntil(() => auth.state.user != null);
    expect(auth.state.user!.displayName, 'Sanni D');
    expect(signedIn, 1);
    expect(signedOut, 0);

    await auth.logOut();
    await reach<AuthWaitPhone>();
    expect(auth.state.user, isNull);
    expect(signedOut, 1);
    expect(signedIn, 1);
  });

  test('changing the number from the code step', () async {
    await reach<AuthWaitPhone>();
    await auth.submitPhone('+15550001111');
    await reach<AuthWaitCode>();

    auth.editPhone();
    expect(auth.state.editingPhone, isTrue);
    auth.cancelEditPhone();
    expect(auth.state.editingPhone, isFalse);

    auth.editPhone();
    await auth.submitPhone('+15550002222');
    expect(auth.state.editingPhone, isFalse);
    expect(td.sent('setAuthenticationPhoneNumber').last['phone_number'],
        '+15550002222');
  });

  test('a code that can\'t be resent has no resend time', () async {
    td.nextCodeType = null;
    await reach<AuthWaitPhone>();
    await auth.submitPhone('+15550001111');
    await reach<AuthWaitCode>();
    expect(auth.state.resendAvailableAt, isNull);
  });

  test('logOutAndWait returns once Telegram is back at the phone step',
      () async {
    td.loggedIn = true;
    td.password = null;
    await reach<AuthReady>();
    expect(await auth.logOutAndWait(), isTrue);
    expect(auth.state.stage, isA<AuthWaitPhone>());
  });

  test('normalizePhoneNumber keeps digits and the leading plus', () {
    expect(normalizePhoneNumber('+91 98765-43210'), '+919876543210');
    expect(normalizePhoneNumber('(555) 000 1111'), '5550001111');
    expect(normalizePhoneNumber('123'), isNull);
    expect(normalizePhoneNumber('+1 555 abc 1111'), isNull);
    expect(normalizePhoneNumber('1234567890123456'), isNull);
  });
}
