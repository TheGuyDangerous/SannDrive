import 'dart:async';

import 'package:sanndrive/shared/services/telegram/td_transport.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_environment.dart';

typedef Json = Map<String, dynamic>;

/// A scripted stand-in for TDLib's JSON interface: it plays Telegram's side
/// of the authorization state machine (and, with [handlers], any other
/// request) so the real [TdlibClient] can be tested without the native
/// library or the network.
class FakeTdlib implements TdTransport {
  FakeTdlib({
    this.validCode = '12345',
    this.password,
    this.passwordHint = '',
    this.needsEmail = false,
    this.registered = true,
    this.loggedIn = false,
    this.databaseKey,
    this.codeType = const {
      '@type': 'authenticationCodeTypeSms',
      'length': 5,
    },
    this.nextCodeType = const {
      '@type': 'authenticationCodeTypeCall',
      'length': 5,
    },
    this.codeTimeout = 60,
  });

  /// The login code Telegram "sent".
  String validCode;

  /// The two-step verification password; null when the account has none.
  String? password;
  String passwordHint;

  /// Telegram requires a login email before sending a code.
  bool needsEmail;
  String validEmailCode = '777777';

  /// False: the number has no account (authorizationStateWaitRegistration).
  bool registered;

  /// A session survives in TDLib's database (survives new clients).
  bool loggedIn;

  /// The key TDLib's database was created with; null while there's none.
  String? databaseKey;

  Json codeType;
  Json? nextCodeType;
  int codeTimeout;

  /// Numbers that Telegram rejects as invalid.
  final invalidPhones = <String>{'+10'};

  /// Answer `setTdlibParameters` with "can't lock" this many times first.
  int lockedAttempts = 0;

  /// Custom responses by request type; return null to fall through, or an
  /// empty map to leave the request unanswered.
  final handlers = <String, Json? Function(int clientId, Json request)>{};

  final _events = StreamController<Json>.broadcast();
  final requests = <Json>[];
  final _started = <int>{};
  int _nextClientId = 1;
  int resends = 0;

  int get lastClientId => _nextClientId - 1;

  /// Requests of [type], each with its `@client_id`.
  List<Json> sent(String type) => [
        for (final r in requests)
          if (r['@type'] == type) r
      ];

  @override
  int createClientId() => _nextClientId++;

  @override
  void send(int clientId, Json request) {
    requests.add({...request, '@client_id': clientId});
    scheduleMicrotask(() => _handle(clientId, request));
  }

  @override
  Json? execute(Json request) => {'@type': 'ok'};

  @override
  Stream<Json> get events => _events.stream;

  /// Pushes an update as if TDLib sent it unprompted.
  void emit(int clientId, Json update) =>
      _events.add({...update, '@client_id': clientId});

  void reply(int clientId, Json request, Json response) => emit(clientId, {
        ...response,
        if (request.containsKey('@extra')) '@extra': request['@extra'],
      });

  void error(int clientId, Json request, int code, String message) => reply(
      clientId, request, {'@type': 'error', 'code': code, 'message': message});

  void authState(int clientId, String type, [Json fields = const {}]) =>
      emit(clientId, {
        '@type': 'updateAuthorizationState',
        'authorization_state': {'@type': type, ...fields},
      });

  void _ok(int clientId, Json request) =>
      reply(clientId, request, {'@type': 'ok'});

  void _sendCode(int clientId, String phone) {
    authState(clientId, 'authorizationStateWaitCode', {
      'code_info': {
        '@type': 'authenticationCodeInfo',
        'phone_number': phone,
        'type': codeType,
        if (nextCodeType != null) 'next_type': nextCodeType,
        'timeout': codeTimeout,
      },
    });
  }

  void _afterFirstFactor(int clientId) {
    final pw = password;
    if (pw != null) {
      authState(clientId, 'authorizationStateWaitPassword', {
        'password_hint': passwordHint,
        'has_recovery_email_address': true,
        'recovery_email_address_pattern': 'a***@example.com',
      });
    } else {
      _ready(clientId);
    }
  }

  void _ready(int clientId) {
    loggedIn = true;
    authState(clientId, 'authorizationStateReady');
  }

  void _close(int clientId) {
    authState(clientId, 'authorizationStateClosing');
    authState(clientId, 'authorizationStateClosed');
  }

  void _handle(int clientId, Json request) {
    final custom = handlers[request['@type']];
    if (custom != null) {
      final response = custom(clientId, request);
      if (response != null) {
        if (response.isNotEmpty) reply(clientId, request, response);
        return;
      }
    }

    switch (request['@type']) {
      case 'getOption':
        reply(clientId, request,
            {'@type': 'optionValueString', 'value': '1.8.99-fake'});
        if (_started.add(clientId)) {
          authState(clientId, 'authorizationStateWaitTdlibParameters');
        }
      case 'setTdlibParameters':
        if (lockedAttempts > 0) {
          lockedAttempts--;
          error(clientId, request, 400,
              'Can\'t lock file "td.binlog", because it is already in use');
          return;
        }
        final key = request['database_encryption_key'] as String? ?? '';
        final existing = databaseKey;
        if (existing != null && existing != key) {
          error(clientId, request, 401, 'Wrong database encryption key');
          return;
        }
        databaseKey = key;
        _ok(clientId, request);
        if (loggedIn) {
          authState(clientId, 'authorizationStateReady');
        } else {
          authState(clientId, 'authorizationStateWaitPhoneNumber');
        }
      case 'setDatabaseEncryptionKey':
        databaseKey = request['new_encryption_key'] as String? ?? '';
        _ok(clientId, request);
      case 'setAuthenticationPhoneNumber':
        final phone = request['phone_number'] as String? ?? '';
        if (invalidPhones.contains(phone)) {
          error(clientId, request, 400, 'PHONE_NUMBER_INVALID');
          return;
        }
        _ok(clientId, request);
        if (!registered) {
          authState(clientId, 'authorizationStateWaitRegistration');
        } else if (needsEmail) {
          authState(clientId, 'authorizationStateWaitEmailAddress');
        } else {
          _sendCode(clientId, phone);
        }
      case 'resendAuthenticationCode':
        resends++;
        _ok(clientId, request);
        final next = nextCodeType;
        if (next != null) codeType = next;
        nextCodeType = null;
        _sendCode(clientId, '+15550001111');
      case 'checkAuthenticationCode':
        if (request['code'] != validCode) {
          error(clientId, request, 400, 'PHONE_CODE_INVALID');
          return;
        }
        _ok(clientId, request);
        _afterFirstFactor(clientId);
      case 'setAuthenticationEmailAddress':
        _ok(clientId, request);
        authState(clientId, 'authorizationStateWaitEmailCode', {
          'code_info': {
            '@type': 'emailAddressAuthenticationCodeInfo',
            'email_address_pattern': 'y***@example.com',
            'length': 6,
          },
        });
      case 'checkAuthenticationEmailCode':
        final code = (request['code'] as Map?)?['code'];
        if (code != validEmailCode) {
          error(clientId, request, 400, 'EMAIL_CODE_INVALID');
          return;
        }
        _ok(clientId, request);
        _afterFirstFactor(clientId);
      case 'checkAuthenticationPassword':
        if (request['password'] != password) {
          error(clientId, request, 400, 'PASSWORD_HASH_INVALID');
          return;
        }
        _ok(clientId, request);
        _ready(clientId);
      case 'logOut':
        _ok(clientId, request);
        loggedIn = false;
        // TDLib destroys its database on logout.
        databaseKey = null;
        authState(clientId, 'authorizationStateLoggingOut');
        _close(clientId);
      case 'close':
        _ok(clientId, request);
        _close(clientId);
      case 'getMe':
        reply(clientId, request, {
          '@type': 'user',
          'id': 777000111,
          'first_name': 'Sanni',
          'last_name': 'D',
          'phone_number': '15550001111',
          'is_premium': false,
        });
      default:
        _ok(clientId, request);
    }
  }
}

/// Directories and key for TDLib without touching the file system or the
/// platform keychain.
class FakeTdlibEnvironment implements TdlibEnvironment {
  FakeTdlibEnvironment({
    this.key = 'a2V5LWZvci10ZXN0cw==',
    this.keyError,
    this.onWipe,
  });

  String key;
  Object? keyError;
  int wipes = 0;

  /// Lets a test reset its [FakeTdlib] database when the client wipes it.
  void Function()? onWipe;

  @override
  Future<String> databaseDirectory() async => '/fake/tdlib';

  @override
  Future<String> filesDirectory() async => '/fake/tdlib_files';

  @override
  Future<String> databaseKey() async {
    final err = keyError;
    if (err != null) throw err;
    return key;
  }

  @override
  Future<void> wipeDatabase() async {
    wipes++;
    onWipe?.call();
  }

  @override
  String get deviceModel => 'Test device';

  @override
  String get systemVersion => 'TestOS 1';

  @override
  String get systemLanguageCode => 'en';

  @override
  String get applicationVersion => '1.0.0';
}
