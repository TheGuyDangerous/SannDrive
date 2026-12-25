import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/services/telegram/credentials.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_client.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_environment.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';

import '../../../support/fake_tdlib.dart';
import '../../../support/wait.dart';

const creds =
    TgCredentials(apiId: 123456, apiHash: '0123456789abcdef0123456789abcdef');

void main() {
  late FakeTdlib td;
  late FakeTdlibEnvironment env;
  late TdlibClient client;
  late List<TgAuthState> seen;

  TdlibClient build() {
    final c = TdlibClient(
      transport: td,
      credentials: creds,
      environment: env,
      retryDelay: const Duration(milliseconds: 1),
    );
    c.authStates.listen(seen.add);
    return c;
  }

  setUp(() {
    td = FakeTdlib();
    env = FakeTdlibEnvironment(onWipe: () {
      // The database (and the session in it) is gone.
      td.databaseKey = null;
      td.loggedIn = false;
    });
    seen = [];
    client = build();
  });

  tearDown(() => client.dispose());

  Future<void> reach<T extends TgAuthState>() =>
      waitUntil(() => client.authState is T);

  group('TDLib parameters', () {
    test('are sent with the build credentials, directories and the key',
        () async {
      await client.start();
      await reach<AuthWaitPhone>();

      final params = td.sent('setTdlibParameters').single;
      expect(params['api_id'], 123456);
      expect(params['api_hash'], '0123456789abcdef0123456789abcdef');
      expect(params['database_directory'], '/fake/tdlib');
      expect(params['files_directory'], '/fake/tdlib_files');
      expect(params['database_encryption_key'], env.key);
      expect(params['use_message_database'], isTrue);
      expect(params['use_file_database'], isTrue);
      expect(params['use_chat_info_database'], isTrue);
      expect(params['use_secret_chats'], isFalse);
      expect(params['use_test_dc'], isFalse);
      expect(params['device_model'], 'Test device');
      expect(params['application_version'], '1.0.0');
    });

    test('start is idempotent and only creates one TDLib client', () async {
      await client.start();
      await client.start();
      await reach<AuthWaitPhone>();
      expect(td.lastClientId, 1);
      expect(td.sent('setTdlibParameters'), hasLength(1));
    });

    test('a database from before keys existed is opened and re-encrypted',
        () async {
      td.databaseKey = '';
      await client.start();
      await reach<AuthWaitPhone>();

      final keys = [
        for (final p in td.sent('setTdlibParameters'))
          p['database_encryption_key']
      ];
      expect(keys, [env.key, '']);
      final rekey = td.sent('setDatabaseEncryptionKey').single;
      expect(rekey['new_encryption_key'], env.key);
      await waitUntil(() => td.databaseKey == env.key);
      expect(env.wipes, 0);
    });

    test('a database whose key is lost is wiped and recreated', () async {
      td.databaseKey = 'some-other-key';
      td.loggedIn = true;
      await client.start();
      await reach<AuthWaitPhone>();

      expect(env.wipes, 1);
      expect(td.sent('close'), hasLength(1));
      // The fresh TDLib client opens a new database with the current key.
      expect(td.lastClientId, 2);
      expect(td.databaseKey, env.key);
    });

    test('waits for a replaced client to release the database lock', () async {
      td.lockedAttempts = 3;
      await client.start();
      await reach<AuthWaitPhone>();
      expect(td.sent('setTdlibParameters'), hasLength(4));
    });

    test('an unavailable keychain fails the start and can be retried',
        () async {
      env.keyError = DatabaseKeyUnavailable(StateError('locked'));
      await client.start();
      await reach<AuthFailed>();
      expect((client.authState as AuthFailed).message, contains('keychain'));
      expect(td.sent('setTdlibParameters'), isEmpty);

      env.keyError = null;
      await client.start();
      await reach<AuthWaitPhone>();
      expect(td.sent('setTdlibParameters'), hasLength(1));
    });

    test('a keychain that cannot hold a key is reported, never skipped',
        () async {
      env.keyError = SecureStorageUnavailable(StateError('no keyring'));
      await client.start();
      await reach<AuthFailed>();
      expect((client.authState as AuthFailed).message, contains('unencrypted'));
      expect(td.sent('setTdlibParameters'), isEmpty);
    });

    test('an existing session goes straight to ready', () async {
      td.loggedIn = true;
      await client.start();
      await reach<AuthReady>();
      expect(seen.whereType<AuthWaitPhone>(), isEmpty);
    });
  });

  group('login', () {
    test('phone, code with delivery info, password with hint, ready', () async {
      td.password = 'hunter2';
      td.passwordHint = 'cat name';
      await client.start();
      await reach<AuthWaitPhone>();

      await client.setPhoneNumber('+15550001111');
      final phoneRequest = td.sent('setAuthenticationPhoneNumber').single;
      expect(phoneRequest['phone_number'], '+15550001111');
      expect((phoneRequest['settings'] as Map)['allow_flash_call'], isFalse);

      await reach<AuthWaitCode>();
      final info = (client.authState as AuthWaitCode).info;
      expect(info.phoneNumber, '+15550001111');
      expect(info.type.kind, AuthCodeKind.sms);
      expect(info.type.length, 5);
      expect(info.nextType?.kind, AuthCodeKind.call);
      expect(info.timeoutSeconds, 60);

      await client.checkCode('12345');
      await reach<AuthWaitPassword>();
      final pw = client.authState as AuthWaitPassword;
      expect(pw.hint, 'cat name');
      expect(pw.hasRecoveryEmail, isTrue);

      await client.checkPassword('hunter2');
      await reach<AuthReady>();
    });

    test('resending the code asks for the next delivery method', () async {
      await client.start();
      await reach<AuthWaitPhone>();
      await client.setPhoneNumber('+15550001111');
      await reach<AuthWaitCode>();

      await client.resendCode();
      final resend = td.sent('resendAuthenticationCode').single;
      expect((resend['reason'] as Map)['@type'], 'resendCodeReasonUserRequest');
      await waitUntil(() =>
          (client.authState as AuthWaitCode).info.type.kind ==
          AuthCodeKind.call);
      expect((client.authState as AuthWaitCode).info.nextType, isNull);
    });

    test('a required login email is set and verified', () async {
      td.needsEmail = true;
      await client.start();
      await reach<AuthWaitPhone>();
      await client.setPhoneNumber('+15550001111');
      await reach<AuthWaitEmail>();

      await client.setEmailAddress('you@example.com');
      await reach<AuthWaitEmailCode>();
      final e = client.authState as AuthWaitEmailCode;
      expect(e.emailPattern, 'y***@example.com');
      expect(e.length, 6);

      await client.checkEmailCode('777777');
      final check = td.sent('checkAuthenticationEmailCode').single;
      expect((check['code'] as Map)['@type'], 'emailAddressAuthenticationCode');
      await reach<AuthReady>();
    });

    test('Telegram errors surface as TgError / FloodWaitException', () async {
      td.password = 'hunter2';
      td.handlers['resendAuthenticationCode'] = (_, __) => {
            '@type': 'error',
            'code': 429,
            'message': 'Too Many Requests: retry after 300',
          };
      await client.start();
      await reach<AuthWaitPhone>();

      await expectLater(
          client.setPhoneNumber('+10'),
          throwsA(isA<TgError>()
              .having((e) => e.message, 'message', 'PHONE_NUMBER_INVALID')));

      await client.setPhoneNumber('+15550001111');
      await reach<AuthWaitCode>();
      await expectLater(
          client.resendCode(),
          throwsA(isA<FloodWaitException>()
              .having((e) => e.seconds, 'seconds', 300)));
      await expectLater(
          client.checkCode('00000'),
          throwsA(isA<TgError>()
              .having((e) => e.message, 'message', 'PHONE_CODE_INVALID')));

      await client.checkCode('12345');
      await reach<AuthWaitPassword>();
      await expectLater(
          client.checkPassword('wrong'),
          throwsA(isA<TgError>()
              .having((e) => e.message, 'message', 'PASSWORD_HASH_INVALID')));
    });

    test('a number without an account is reported as unsupported', () async {
      td.registered = false;
      await client.start();
      await reach<AuthWaitPhone>();
      await client.setPhoneNumber('+15550001111');
      await reach<AuthUnsupported>();
      expect((client.authState as AuthUnsupported).reason,
          AuthUnsupportedReason.registration);
    });

    test('getMe returns the signed-in user', () async {
      td.loggedIn = true;
      await client.start();
      await reach<AuthReady>();
      final me = await client.getMe();
      expect(me.displayName, 'Sanni D');
      expect(me.formattedPhone, '+15550001111');
      expect(me.initial, 'S');
    });
  });

  group('logout', () {
    test('goes through logging out and back to the phone step on a new client',
        () async {
      td.loggedIn = true;
      await client.start();
      await reach<AuthReady>();

      await client.logOut();
      await reach<AuthWaitPhone>();
      expect(seen.whereType<AuthLoggingOut>(), isNotEmpty);
      expect(td.lastClientId, 2);
      expect(td.sent('setTdlibParameters').last['@client_id'], 2);
      expect(td.loggedIn, isFalse);
    });

    test('pending requests fail when the client closes, then it reopens',
        () async {
      td.loggedIn = true;
      await client.start();
      await reach<AuthReady>();

      var closed = false;
      td.handlers['getMe'] = (clientId, _) {
        if (closed) return null;
        closed = true;
        scheduleMicrotask(
            () => td.authState(clientId, 'authorizationStateClosed'));
        return const {};
      };
      await expectLater(client.getMe(), throwsA(isA<TgError>()));
      await waitUntil(() => td.lastClientId == 2);
      await reach<AuthReady>();
    });

    test('dispose closes the TDLib client', () async {
      await client.start();
      await reach<AuthWaitPhone>();
      client.dispose();
      expect(td.sent('close'), hasLength(1));
      await expectLater(client.getMe(), throwsA(isA<TgError>()));
    });
  });

  group('parsing', () {
    test('every code delivery type maps onto a kind', () {
      final cases = {
        'authenticationCodeTypeTelegramMessage': AuthCodeKind.telegramMessage,
        'authenticationCodeTypeSms': AuthCodeKind.sms,
        'authenticationCodeTypeSmsWord': AuthCodeKind.smsWord,
        'authenticationCodeTypeSmsPhrase': AuthCodeKind.smsPhrase,
        'authenticationCodeTypeCall': AuthCodeKind.call,
        'authenticationCodeTypeFlashCall': AuthCodeKind.flashCall,
        'authenticationCodeTypeMissedCall': AuthCodeKind.missedCall,
        'authenticationCodeTypeFragment': AuthCodeKind.fragment,
        'authenticationCodeTypeFirebaseAndroid': AuthCodeKind.firebase,
        'authenticationCodeTypeFirebaseIos': AuthCodeKind.firebase,
        'authenticationCodeTypeSomethingNew': AuthCodeKind.unknown,
      };
      cases.forEach((type, kind) {
        expect(parseCodeType({'@type': type})?.kind, kind, reason: type);
      });
      expect(parseCodeType(null), isNull);

      final word = parseCodeType(
          {'@type': 'authenticationCodeTypeSmsWord', 'first_letter': 'K'})!;
      expect(word.hint, 'K');
      expect(word.numeric, isFalse);
      final missed = parseCodeType({
        '@type': 'authenticationCodeTypeMissedCall',
        'phone_number_prefix': '+44 20',
        'length': 4,
      })!;
      expect(missed.hint, '+44 20');
      expect(missed.length, 4);
      expect(missed.numeric, isTrue);
    });

    test('internal authorization states are not exposed', () {
      expect(
          parseAuthorizationState(
              {'@type': 'authorizationStateWaitTdlibParameters'}),
          isNull);
      expect(parseAuthorizationState({'@type': 'authorizationStateClosed'}),
          isNull);
      expect(
          parseAuthorizationState(
              {'@type': 'authorizationStateWaitPremiumPurchase'}),
          isA<AuthUnsupported>());
    });

    test('flood waits are read from both TDLib and MTProto errors', () {
      expect(floodWaitSeconds(429, 'Too Many Requests: retry after 17'), 17);
      expect(floodWaitSeconds(420, 'FLOOD_WAIT_42'), 42);
      expect(floodWaitSeconds(400, 'PHONE_CODE_INVALID'), isNull);
      expect(
          tdErrorToException({'code': 400, 'message': 'PHONE_NUMBER_INVALID'}),
          isA<TgError>());
    });
  });
}
