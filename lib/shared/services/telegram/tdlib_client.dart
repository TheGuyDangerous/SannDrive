import 'dart:async';

import '../../models/drive_item.dart';
import 'credentials.dart';
import 'td_transport.dart';
import 'tdlib_environment.dart';
import 'tg_client.dart';

/// Converts a TDLib `error` object into the exception SannDrive throws.
Exception tdErrorToException(Map<String, dynamic> err) {
  final code = (err['code'] as num?)?.toInt() ?? 0;
  final message = err['message'] as String? ?? 'Unknown Telegram error';
  final seconds = floodWaitSeconds(code, message);
  if (seconds != null) return FloodWaitException(seconds);
  return TgError(code, message);
}

/// The wait of a rate-limit error: TDLib reports `429 Too Many Requests:
/// retry after N`; raw MTProto errors look like `FLOOD_WAIT_N`.
int? floodWaitSeconds(int code, String message) {
  if (code == 429) {
    final m = RegExp(r'retry after (\d+)').firstMatch(message);
    if (m != null) return int.parse(m.group(1)!);
  }
  final raw = RegExp(r'FLOOD_WAIT_(\d+)').firstMatch(message);
  if (raw != null) return int.parse(raw.group(1)!);
  return null;
}

AuthCodeType? parseCodeType(Object? json) {
  if (json is! Map) return null;
  final length = (json['length'] as num?)?.toInt() ?? 0;
  String text(String key) => json[key] is String ? json[key] as String : '';
  return switch (json['@type']) {
    'authenticationCodeTypeTelegramMessage' =>
      AuthCodeType(AuthCodeKind.telegramMessage, length: length),
    'authenticationCodeTypeSms' =>
      AuthCodeType(AuthCodeKind.sms, length: length),
    'authenticationCodeTypeSmsWord' =>
      AuthCodeType(AuthCodeKind.smsWord, hint: text('first_letter')),
    'authenticationCodeTypeSmsPhrase' =>
      AuthCodeType(AuthCodeKind.smsPhrase, hint: text('first_word')),
    'authenticationCodeTypeCall' =>
      AuthCodeType(AuthCodeKind.call, length: length),
    'authenticationCodeTypeFlashCall' =>
      AuthCodeType(AuthCodeKind.flashCall, hint: text('pattern')),
    'authenticationCodeTypeMissedCall' => AuthCodeType(AuthCodeKind.missedCall,
        length: length, hint: text('phone_number_prefix')),
    'authenticationCodeTypeFragment' =>
      AuthCodeType(AuthCodeKind.fragment, length: length, hint: text('url')),
    'authenticationCodeTypeFirebaseAndroid' ||
    'authenticationCodeTypeFirebaseIos' =>
      AuthCodeType(AuthCodeKind.firebase, length: length),
    _ => AuthCodeType(AuthCodeKind.unknown, length: length),
  };
}

AuthCodeInfo parseCodeInfo(Object? json) {
  final info = json is Map ? json : const {};
  return AuthCodeInfo(
    phoneNumber: info['phone_number'] as String? ?? '',
    type:
        parseCodeType(info['type']) ?? const AuthCodeType(AuthCodeKind.unknown),
    nextType: parseCodeType(info['next_type']),
    timeoutSeconds: (info['timeout'] as num?)?.toInt() ?? 0,
  );
}

/// Maps a TDLib `AuthorizationState` onto [TgAuthState]. Returns null for the
/// internal states the client handles itself (parameters, closing, closed).
TgAuthState? parseAuthorizationState(Map<String, dynamic> state) {
  String text(String key) => state[key] is String ? state[key] as String : '';
  return switch (state['@type']) {
    'authorizationStateWaitPhoneNumber' => const AuthWaitPhone(),
    'authorizationStateWaitCode' =>
      AuthWaitCode(parseCodeInfo(state['code_info'])),
    'authorizationStateWaitPassword' => AuthWaitPassword(
        hint: text('password_hint'),
        hasRecoveryEmail: state['has_recovery_email_address'] == true,
        recoveryEmailPattern: text('recovery_email_address_pattern'),
      ),
    'authorizationStateWaitEmailAddress' => const AuthWaitEmail(),
    'authorizationStateWaitEmailCode' => () {
        final info = state['code_info'];
        return AuthWaitEmailCode(
          emailPattern: info is Map && info['email_address_pattern'] is String
              ? info['email_address_pattern'] as String
              : '',
          length: info is Map ? (info['length'] as num?)?.toInt() ?? 0 : 0,
        );
      }(),
    'authorizationStateWaitRegistration' =>
      const AuthUnsupported(AuthUnsupportedReason.registration),
    'authorizationStateWaitPremiumPurchase' =>
      const AuthUnsupported(AuthUnsupportedReason.premiumPurchase),
    'authorizationStateWaitOtherDeviceConfirmation' =>
      const AuthUnsupported(AuthUnsupportedReason.otherDevice),
    'authorizationStateReady' => const AuthReady(),
    'authorizationStateLoggingOut' => const AuthLoggingOut(),
    _ => null,
  };
}

TgUser parseUser(Map<String, dynamic> user) => TgUser(
      id: (user['id'] as num?)?.toInt() ?? 0,
      firstName: user['first_name'] as String? ?? '',
      lastName: user['last_name'] as String? ?? '',
      phoneNumber: user['phone_number'] as String? ?? '',
      isPremium: user['is_premium'] == true,
    );

const sannDriveCaptionPrefix = '#sanndrive';

String? sannDriveCaptionTag(Map<String, dynamic> content) {
  final caption =
      (content['caption'] as Map<String, dynamic>?)?['text'] as String?;
  if (caption == null) return null;
  for (final line in caption.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith(sannDriveCaptionPrefix)) return trimmed;
  }
  return null;
}

DriveItem? driveItemFromMessage(Map<String, dynamic> message) {
  final content = message['content'];
  if (content is! Map<String, dynamic>) return null;
  if (content['@type'] != 'messageDocument') return null;
  final doc = content['document'];
  if (doc is! Map<String, dynamic>) return null;
  final messageId = (message['id'] as num?)?.toInt();
  if (messageId == null) return null;

  var name = (doc['file_name'] as String?)?.trim() ?? '';
  final tag = sannDriveCaptionTag(content);
  if (tag != null) {
    final tagged = tag.substring(sannDriveCaptionPrefix.length).trim();
    if (tagged.isNotEmpty) name = tagged;
  }
  if (name.isEmpty) name = 'Document $messageId';

  final file = doc['document'] as Map<String, dynamic>?;
  var size = (file?['size'] as num?)?.toInt() ?? 0;
  if (size <= 0) size = (file?['expected_size'] as num?)?.toInt() ?? 0;
  final date = (message['date'] as num?)?.toInt() ?? 0;

  return DriveItem(
    id: 'tg-$messageId',
    name: name,
    size: size < 0 ? 0 : size,
    modified: date > 0
        ? DateTime.fromMillisecondsSinceEpoch(date * 1000)
        : DateTime.now(),
    ext: extOf(name),
    tgMessageId: messageId,
    captionTag: tag,
  );
}

class _PendingUpload {
  final StreamController<double> controller;
  int? fileId;

  _PendingUpload(this.controller);
}

/// [TgClient] on top of TDLib's JSON interface.
///
/// One instance owns one TDLib client at a time; after a logout (or a
/// database reset) it transparently opens a fresh one.
class TdlibClient implements TgClient {
  TdlibClient({
    required TdTransport transport,
    required this.credentials,
    required TdlibEnvironment environment,
    this.retryDelay = const Duration(milliseconds: 250),
  })  : _transport = transport,
        _env = environment;

  final TgCredentials credentials;
  final TdTransport _transport;
  final TdlibEnvironment _env;

  /// Pause between attempts while a previous client still holds the
  /// database lock.
  final Duration retryDelay;

  final _authStates = StreamController<TgAuthState>.broadcast();
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _uploadsByMessage = <int, _PendingUpload>{};
  final _uploadsByFile = <int, _PendingUpload>{};

  StreamSubscription<Map<String, dynamic>>? _events;
  TgAuthState _auth = const AuthStarting();
  int _clientId = -1;
  int _extraSeq = 0;
  bool _waitingParameters = false;
  bool _wipeOnClose = false;
  bool _wiped = false;
  bool _disposed = false;
  int? _savedMessagesChat;

  @override
  TgAuthState get authState => _auth;

  @override
  Stream<TgAuthState> get authStates => _authStates.stream;

  void _setAuth(TgAuthState state) {
    _auth = state;
    if (!_authStates.isClosed) _authStates.add(state);
  }

  @override
  Future<void> start() async {
    if (_disposed) return;
    if (_auth is AuthFailed) {
      _setAuth(const AuthStarting());
      if (_clientId >= 0 && _waitingParameters) {
        await _sendParameters();
        return;
      }
    }
    if (_clientId >= 0) return;
    _events ??= _transport.events.listen(_onEvent);
    _open();
  }

  void _open() {
    _clientId = _transport.createClientId();
    // TDLib starts sending updates once the client received any request.
    _transport.send(_clientId, {'@type': 'getOption', 'name': 'version'});
  }

  void _onEvent(Map<String, dynamic> event) {
    final clientId = event['@client_id'];
    if (clientId is int && clientId != _clientId) return;

    final extra = event['@extra'];
    if (extra is int) {
      final completer = _pending.remove(extra);
      if (completer != null) {
        if (event['@type'] == 'error') {
          completer.completeError(tdErrorToException(event));
        } else {
          completer.complete(event);
        }
      }
      return;
    }

    switch (event['@type']) {
      case 'updateAuthorizationState':
        final state = event['authorization_state'];
        if (state is Map<String, dynamic>) _onAuthorizationState(state);
      case 'updateFile':
        final file = event['file'];
        if (file is Map<String, dynamic>) _onFile(file);
      case 'updateMessageSendSucceeded':
        _finishUpload(event['old_message_id'], null);
      case 'updateMessageSendFailed':
        final err = event['error'];
        _finishUpload(
          event['old_message_id'],
          err is Map<String, dynamic>
              ? tdErrorToException(err)
              : const TgError(0, 'Upload failed'),
        );
    }
  }

  void _onAuthorizationState(Map<String, dynamic> state) {
    switch (state['@type']) {
      case 'authorizationStateWaitTdlibParameters':
        _waitingParameters = true;
        unawaited(_sendParameters());
      case 'authorizationStateClosing':
        break;
      case 'authorizationStateClosed':
        unawaited(_onClosed());
      default:
        final parsed = parseAuthorizationState(state);
        if (parsed != null) _setAuth(parsed);
    }
  }

  Future<void> _sendParameters() async {
    final clientId = _clientId;
    final String key;
    final String databaseDir;
    final String filesDir;
    try {
      key = await _env.databaseKey();
      databaseDir = await _env.databaseDirectory();
      filesDir = await _env.filesDirectory();
    } catch (e) {
      if (clientId == _clientId) {
        _setAuth(AuthFailed(e is DatabaseKeyUnavailable
            ? e.toString()
            : 'Couldn\'t prepare SannDrive\'s local storage.'));
      }
      return;
    }

    for (var attempt = 0;; attempt++) {
      if (_disposed || clientId != _clientId) return;
      try {
        await _setParameters(key, databaseDir, filesDir);
        _waitingParameters = false;
        return;
      } on TgError catch (e) {
        if (_disposed || clientId != _clientId) return;
        if (_isWrongKey(e)) {
          await _recoverDatabase(key, databaseDir, filesDir);
          return;
        }
        // A client we just replaced may still be releasing the database.
        if (_isLocked(e) && attempt < 20) {
          await Future<void>.delayed(retryDelay);
          continue;
        }
        _setAuth(AuthFailed('Telegram couldn\'t start: ${e.message}'));
        return;
      } catch (e) {
        if (clientId == _clientId) {
          _setAuth(AuthFailed('Telegram couldn\'t start: $e'));
        }
        return;
      }
    }
  }

  Future<Map<String, dynamic>> _setParameters(
          String key, String databaseDir, String filesDir) =>
      _request({
        '@type': 'setTdlibParameters',
        'use_test_dc': false,
        'database_directory': databaseDir,
        'files_directory': filesDir,
        'database_encryption_key': key,
        'use_file_database': true,
        'use_chat_info_database': true,
        'use_message_database': true,
        'use_secret_chats': false,
        'api_id': credentials.apiId,
        'api_hash': credentials.apiHash,
        'system_language_code': _env.systemLanguageCode,
        'device_model': _env.deviceModel,
        'system_version': _env.systemVersion,
        'application_version': _env.applicationVersion,
      });

  static bool _isWrongKey(TgError e) =>
      e.code == 401 || e.message.toLowerCase().contains('encryption key');

  static bool _isLocked(TgError e) {
    final m = e.message.toLowerCase();
    return m.contains('lock') || m.contains('in use');
  }

  // The database doesn't open with the stored key. A database from before
  // keys existed is unencrypted: open it without a key and encrypt it with
  // the new one. Otherwise the key is gone and the only way forward is a
  // fresh database (and a new login).
  Future<void> _recoverDatabase(
      String key, String databaseDir, String filesDir) async {
    if (key.isNotEmpty) {
      try {
        await _setParameters('', databaseDir, filesDir);
        _waitingParameters = false;
        unawaited(_request({
          '@type': 'setDatabaseEncryptionKey',
          'new_encryption_key': key,
        }).then<void>((_) {}, onError: (Object _) {}));
        return;
      } on TgError catch (e) {
        if (!_isWrongKey(e)) {
          _setAuth(AuthFailed('Telegram couldn\'t start: ${e.message}'));
          return;
        }
      } catch (e) {
        _setAuth(AuthFailed('Telegram couldn\'t start: $e'));
        return;
      }
    }
    if (_wiped) {
      _setAuth(const AuthFailed(
          'SannDrive\'s local Telegram database can\'t be opened.'));
      return;
    }
    _wipeOnClose = true;
    _transport.send(_clientId, {'@type': 'close'});
  }

  Future<void> _onClosed() async {
    _savedMessagesChat = null;
    _waitingParameters = false;
    _failPending(const TgError(500, 'The Telegram client was closed'));
    if (_disposed) return;
    _setAuth(const AuthStarting());
    if (_wipeOnClose) {
      _wipeOnClose = false;
      _wiped = true;
      try {
        await _env.wipeDatabase();
      } catch (_) {
        // A leftover file only means the next open fails and reports it.
      }
    }
    if (_disposed) return;
    _open();
  }

  Future<Map<String, dynamic>> _request(Map<String, dynamic> request) {
    if (_disposed || _clientId < 0) {
      return Future.error(const TgError(0, 'Telegram isn\'t running'));
    }
    final extra = ++_extraSeq;
    final completer = Completer<Map<String, dynamic>>();
    _pending[extra] = completer;
    _transport.send(_clientId, {...request, '@extra': extra});
    return completer.future;
  }

  Future<void> _call(Map<String, dynamic> request) async {
    await _request(request);
  }

  @override
  Future<void> setPhoneNumber(String phoneNumber) => _call({
        '@type': 'setAuthenticationPhoneNumber',
        'phone_number': phoneNumber,
        'settings': {
          '@type': 'phoneNumberAuthenticationSettings',
          'allow_flash_call': false,
          'allow_missed_call': false,
          'is_current_phone_number': false,
          'has_unknown_phone_number': false,
          'allow_sms_retriever_api': false,
          'authentication_tokens': <String>[],
        },
      });

  @override
  Future<void> resendCode() => _call({
        '@type': 'resendAuthenticationCode',
        'reason': {'@type': 'resendCodeReasonUserRequest'},
      });

  @override
  Future<void> checkCode(String code) =>
      _call({'@type': 'checkAuthenticationCode', 'code': code});

  @override
  Future<void> checkPassword(String password) =>
      _call({'@type': 'checkAuthenticationPassword', 'password': password});

  @override
  Future<void> setEmailAddress(String email) =>
      _call({'@type': 'setAuthenticationEmailAddress', 'email_address': email});

  @override
  Future<void> checkEmailCode(String code) => _call({
        '@type': 'checkAuthenticationEmailCode',
        'code': {'@type': 'emailAddressAuthenticationCode', 'code': code},
      });

  @override
  Future<void> logOut() => _call({'@type': 'logOut'});

  @override
  Future<TgUser> getMe() async => parseUser(await _request({'@type': 'getMe'}));

  Future<int> _savedMessagesChatId() async {
    final cached = _savedMessagesChat;
    if (cached != null) return cached;
    final me = await _request({'@type': 'getMe'});
    final chat = await _request({
      '@type': 'createPrivateChat',
      'user_id': me['id'],
      'force': false,
    });
    final id = (chat['id'] as num).toInt();
    _savedMessagesChat = id;
    return id;
  }

  @override
  Stream<double> upload(String path, {String? caption}) {
    final controller = StreamController<double>();
    _startUpload(path, caption, controller);
    return controller.stream;
  }

  Future<void> _startUpload(
    String path,
    String? caption,
    StreamController<double> controller,
  ) async {
    try {
      final chatId = await _savedMessagesChatId();
      final message = await _request({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageDocument',
          'document': {'@type': 'inputFileLocal', 'path': path},
          if (caption != null && caption.isNotEmpty)
            'caption': {'@type': 'formattedText', 'text': caption},
        },
      });
      final pending = _PendingUpload(controller);
      final messageId = (message['id'] as num?)?.toInt();
      if (messageId != null) _uploadsByMessage[messageId] = pending;
      final file = ((message['content'] as Map<String, dynamic>?)?['document']
          as Map<String, dynamic>?)?['document'] as Map<String, dynamic>?;
      final id = (file?['id'] as num?)?.toInt();
      if (id != null) {
        pending.fileId = id;
        _uploadsByFile[id] = pending;
      }
      controller.add(0.0);
    } catch (e) {
      if (!controller.isClosed) {
        controller.addError(e);
        await controller.close();
      }
    }
  }

  void _onFile(Map<String, dynamic> file) {
    final id = (file['id'] as num?)?.toInt();
    if (id == null) return;
    final pending = _uploadsByFile[id];
    if (pending == null || pending.controller.isClosed) return;
    final remote = file['remote'] as Map<String, dynamic>?;
    if (remote == null) return;
    final uploaded = (remote['uploaded_size'] as num?)?.toDouble() ?? 0;
    var total = (file['size'] as num?)?.toDouble() ?? 0;
    if (total <= 0) total = (file['expected_size'] as num?)?.toDouble() ?? 0;
    if (total > 0) {
      pending.controller.add((uploaded / total).clamp(0.0, 1.0));
    }
  }

  void _finishUpload(dynamic oldMessageId, Exception? error) {
    final id = (oldMessageId as num?)?.toInt();
    if (id == null) return;
    final pending = _uploadsByMessage.remove(id);
    if (pending == null) return;
    final fileId = pending.fileId;
    if (fileId != null) _uploadsByFile.remove(fileId);
    if (pending.controller.isClosed) return;
    if (error == null) {
      pending.controller.add(1.0);
    } else {
      pending.controller.addError(error);
    }
    pending.controller.close();
  }

  Future<List<Map<String, dynamic>>> listDocuments({int max = 500}) async {
    final chatId = await _savedMessagesChatId();
    final out = <Map<String, dynamic>>[];
    var from = 0;
    while (out.length < max) {
      final found = await _request({
        '@type': 'searchChatMessages',
        'chat_id': chatId,
        'query': '',
        'from_message_id': from,
        'offset': 0,
        'limit': 100,
        'filter': {'@type': 'searchMessagesFilterDocument'},
      });
      final messages = found['messages'];
      if (messages is! List || messages.isEmpty) break;
      for (final m in messages) {
        if (m is Map<String, dynamic>) out.add(m);
      }
      var next = (found['next_from_message_id'] as num?)?.toInt() ?? 0;
      if (next == 0) {
        final last = messages.last;
        next = last is Map<String, dynamic>
            ? (last['id'] as num?)?.toInt() ?? 0
            : 0;
        if (next == from) break;
      }
      if (next == 0) break;
      from = next;
    }
    return out;
  }

  @override
  Future<List<DriveItem>> fetchDriveItems() async {
    final messages = await listDocuments();
    final items = <DriveItem>[];
    for (final message in messages) {
      final item = driveItemFromMessage(message);
      if (item != null) items.add(item);
    }
    return items;
  }

  void _failPending(Object error) {
    final pending = [..._pending.values];
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final upload in _uploadsByMessage.values) {
      if (!upload.controller.isClosed) {
        upload.controller.addError(error);
        upload.controller.close();
      }
    }
    _uploadsByMessage.clear();
    _uploadsByFile.clear();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_clientId >= 0) _transport.send(_clientId, {'@type': 'close'});
    _events?.cancel();
    _events = null;
    _failPending(const TgError(0, 'Client disposed'));
    _authStates.close();
  }
}
