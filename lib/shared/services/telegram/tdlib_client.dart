import 'dart:async';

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

String _two(int v) => v.toString().padLeft(2, '0');

String _stamp(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)} '
    '${_two(d.hour)}.${_two(d.minute)}.${_two(d.second)}';

String _extFromMime(String mime, String fallback) {
  final sub = mime.split('/').last.toLowerCase();
  return switch (sub) {
    'jpeg' => 'jpg',
    'mpeg' => 'mp3',
    'quicktime' => 'mov',
    'x-matroska' => 'mkv',
    '' => fallback,
    _ => RegExp(r'^[a-z0-9]{1,5}$').hasMatch(sub) ? sub : fallback,
  };
}

/// Reads a Saved Messages message into a [SavedFile]; null for messages
/// without a file (text, stickers, polls, ...).
SavedFile? savedFileFromMessage(Map<String, dynamic> message) {
  final content = message['content'];
  if (content is! Map<String, dynamic>) return null;
  final messageId = (message['id'] as num?)?.toInt();
  if (messageId == null) return null;

  Object? media;
  Object? file;
  final SavedFileKind kind;
  switch (content['@type']) {
    case 'messageDocument':
      media = content['document'];
      file = media is Map ? media['document'] : null;
      kind = SavedFileKind.document;
    case 'messageVideo':
      media = content['video'];
      file = media is Map ? media['video'] : null;
      kind = SavedFileKind.video;
    case 'messageAudio':
      media = content['audio'];
      file = media is Map ? media['audio'] : null;
      kind = SavedFileKind.audio;
    case 'messageAnimation':
      media = content['animation'];
      file = media is Map ? media['animation'] : null;
      kind = SavedFileKind.animation;
    case 'messageVoiceNote':
      media = content['voice_note'];
      file = media is Map ? media['voice'] : null;
      kind = SavedFileKind.voiceNote;
    case 'messageVideoNote':
      media = content['video_note'];
      file = media is Map ? media['video'] : null;
      kind = SavedFileKind.videoNote;
    case 'messagePhoto':
      final photo = content['photo'];
      final sizes = photo is Map ? photo['sizes'] : null;
      Map? best;
      var bestArea = -1;
      if (sizes is List) {
        for (final size in sizes.whereType<Map>()) {
          final area = ((size['width'] as num?)?.toInt() ?? 0) *
              ((size['height'] as num?)?.toInt() ?? 0);
          if (area >= bestArea) {
            best = size;
            bestArea = area;
          }
        }
      }
      file = best?['photo'];
      kind = SavedFileKind.photo;
    default:
      return null;
  }
  if (file is! Map) return null;
  final fileId = (file['id'] as num?)?.toInt();
  if (fileId == null) return null;

  final date = DateTime.fromMillisecondsSinceEpoch(
      ((message['date'] as num?)?.toInt() ?? 0) * 1000);
  final mime = media is Map ? media['mime_type'] as String? ?? '' : '';
  var name = media is Map ? (media['file_name'] as String? ?? '').trim() : '';
  if (name.isEmpty) {
    name = switch (kind) {
      SavedFileKind.photo => 'Photo ${_stamp(date)}.jpg',
      SavedFileKind.video =>
        'Video ${_stamp(date)}.${_extFromMime(mime, 'mp4')}',
      SavedFileKind.audio =>
        'Audio ${_stamp(date)}.${_extFromMime(mime, 'mp3')}',
      SavedFileKind.voiceNote => 'Voice note ${_stamp(date)}.ogg',
      SavedFileKind.videoNote => 'Video message ${_stamp(date)}.mp4',
      SavedFileKind.animation =>
        'Animation ${_stamp(date)}.${_extFromMime(mime, 'mp4')}',
      SavedFileKind.document => 'Document $messageId',
    };
  }

  var size = (file['size'] as num?)?.toInt() ?? 0;
  if (size <= 0) size = (file['expected_size'] as num?)?.toInt() ?? 0;
  final local = file['local'];
  final localPath = local is Map &&
          local['is_downloading_completed'] == true &&
          (local['path'] as String? ?? '').isNotEmpty
      ? local['path'] as String
      : null;
  final caption = content['caption'];

  return SavedFile(
    messageId: messageId,
    fileId: fileId,
    fileName: name,
    mimeType: mime,
    size: size < 0 ? 0 : size,
    date: date,
    caption: caption is Map ? caption['text'] as String? ?? '' : '',
    kind: kind,
    localPath: localPath,
  );
}

/// Saved Messages filters that together cover every file-like message.
const savedFileFilters = [
  'searchMessagesFilterDocument',
  'searchMessagesFilterPhotoAndVideo',
  'searchMessagesFilterAudio',
  'searchMessagesFilterVoiceNote',
  'searchMessagesFilterVideoNote',
  'searchMessagesFilterAnimation',
];

class _Upload {
  _Upload(this.controller);

  final StreamController<UploadEvent> controller;
  int? messageId;
  int? fileId;
  bool canceled = false;

  bool get open => !controller.isClosed && !canceled;
}

class _Download {
  _Download(this.controller);

  final StreamController<DownloadEvent> controller;
  int? fileId;
  bool finished = false;

  bool get open => !controller.isClosed && !finished;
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
  final _changes = StreamController<SavedMessagesChange>.broadcast();
  final _uploadsByMessage = <int, _Upload>{};
  final _uploadsByFile = <int, _Upload>{};
  final _downloadsByFile = <int, _Download>{};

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
        _uploadSucceeded(event);
      case 'updateMessageSendFailed':
        _uploadFailed(event);
      case 'updateNewMessage':
        final message = event['message'];
        if (message is Map<String, dynamic>) _onNewMessage(message);
      case 'updateMessageContent':
        _onMessageContent(event);
      case 'updateDeleteMessages':
        _onDeleteMessages(event);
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
        if (parsed == null) return;
        _setAuth(parsed);
        // Learn the Saved Messages chat early so live updates can be
        // filtered to it.
        if (parsed is AuthReady) {
          unawaited(_savedMessagesChatId()
              .then<void>((_) {}, onError: (Object _) {}));
        }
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

  bool _isSavedChat(Object? chatId) =>
      chatId is num && chatId.toInt() == _savedMessagesChat;

  // ---- Live changes -------------------------------------------------------

  @override
  Stream<SavedMessagesChange> get savedMessagesChanges => _changes.stream;

  void _emitChange(SavedMessagesChange change) {
    if (!_changes.isClosed) _changes.add(change);
  }

  void _onNewMessage(Map<String, dynamic> message) {
    if (!_isSavedChat(message['chat_id'])) return;
    // Our own uploads arrive here while still sending; they are reported
    // through their upload stream once Telegram has them.
    if (message['sending_state'] != null) return;
    final file = savedFileFromMessage(message);
    if (file != null) _emitChange(SavedFileChanged(file));
  }

  Future<void> _onMessageContent(Map<String, dynamic> event) async {
    final chatId = event['chat_id'];
    if (!_isSavedChat(chatId)) return;
    try {
      final message = await _request({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': event['message_id'],
      });
      final file = savedFileFromMessage(message);
      if (file != null) _emitChange(SavedFileChanged(file));
    } catch (_) {
      // Gone again or unreachable; the next full sync settles it.
    }
  }

  void _onDeleteMessages(Map<String, dynamic> event) {
    if (!_isSavedChat(event['chat_id'])) return;
    // Messages merely evicted from TDLib's cache are still in Telegram.
    if (event['is_permanent'] != true || event['from_cache'] == true) return;
    final ids = event['message_ids'];
    if (ids is! List) return;
    _emitChange(SavedMessagesDeleted([
      for (final id in ids)
        if (id is num) id.toInt()
    ]));
  }

  // ---- Listing --------------------------------------------------------------

  @override
  Future<List<SavedFile>> listSavedFiles() async {
    final chatId = await _savedMessagesChatId();
    final byId = <int, SavedFile>{};
    for (final filter in savedFileFilters) {
      var from = 0;
      while (true) {
        final found = await _request({
          '@type': 'searchChatMessages',
          'chat_id': chatId,
          'query': '',
          'from_message_id': from,
          'offset': 0,
          'limit': 100,
          'filter': {'@type': filter},
        });
        final messages = found['messages'];
        if (messages is! List || messages.isEmpty) break;
        for (final m in messages.whereType<Map<String, dynamic>>()) {
          final file = savedFileFromMessage(m);
          if (file != null) byId[file.messageId] = file;
        }
        final next = (found['next_from_message_id'] as num?)?.toInt() ?? 0;
        if (next == 0 || next == from) break;
        from = next;
      }
    }
    return byId.values.toList();
  }

  // ---- Upload ---------------------------------------------------------------

  @override
  Stream<UploadEvent> uploadFile(String path, {required String caption}) {
    late final _Upload upload;
    final controller = StreamController<UploadEvent>(
      onListen: () => _startUpload(path, caption, upload),
      onCancel: () => _cancelUpload(upload),
    );
    upload = _Upload(controller);
    return controller.stream;
  }

  Future<void> _startUpload(String path, String caption, _Upload upload) async {
    try {
      final chatId = await _savedMessagesChatId();
      final message = await _request({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageDocument',
          'document': {'@type': 'inputFileLocal', 'path': path},
          // Keep every file a plain document, byte for byte.
          'disable_content_type_detection': true,
          'caption': {'@type': 'formattedText', 'text': caption},
        },
      });
      final messageId = (message['id'] as num?)?.toInt();
      final sent = savedFileFromMessage(message);
      upload.messageId = messageId;
      if (upload.canceled) {
        if (messageId != null) _deletePending(chatId, messageId);
        return;
      }
      if (messageId != null) _uploadsByMessage[messageId] = upload;
      if (sent != null) {
        upload.fileId = sent.fileId;
        _uploadsByFile[sent.fileId] = upload;
      }
      upload.controller.add(UploadProgress(0, sent?.size ?? 0));
    } catch (e) {
      if (upload.open) {
        upload.controller.addError(e);
        await upload.controller.close();
      }
    }
  }

  void _deletePending(int chatId, int messageId) {
    unawaited(_request({
      '@type': 'deleteMessages',
      'chat_id': chatId,
      'message_ids': [messageId],
      'revoke': true,
    }).then<void>((_) {}, onError: (Object _) {}));
  }

  void _cancelUpload(_Upload upload) {
    if (upload.canceled || upload.controller.isClosed) return;
    upload.canceled = true;
    final messageId = upload.messageId;
    if (messageId != null) _uploadsByMessage.remove(messageId);
    final fileId = upload.fileId;
    if (fileId != null) _uploadsByFile.remove(fileId);
    final chatId = _savedMessagesChat;
    // Deleting the message that is still being sent stops its upload.
    if (messageId != null && chatId != null) _deletePending(chatId, messageId);
  }

  _Upload? _takeUpload(Object? oldMessageId) {
    if (oldMessageId is! num) return null;
    final upload = _uploadsByMessage.remove(oldMessageId.toInt());
    final fileId = upload?.fileId;
    if (fileId != null) _uploadsByFile.remove(fileId);
    return upload;
  }

  void _uploadSucceeded(Map<String, dynamic> event) {
    final upload = _takeUpload(event['old_message_id']);
    if (upload == null || !upload.open) return;
    final message = event['message'];
    final file =
        message is Map<String, dynamic> ? savedFileFromMessage(message) : null;
    if (file == null) {
      upload.controller.addError(const TgError(0, 'Upload failed'));
    } else {
      upload.controller.add(UploadDone(file));
    }
    upload.controller.close();
  }

  void _uploadFailed(Map<String, dynamic> event) {
    final upload = _takeUpload(event['old_message_id']);
    if (upload == null || !upload.open) return;
    final err = event['error'];
    upload.controller.addError(err is Map<String, dynamic>
        ? tdErrorToException(err)
        : const TgError(0, 'Upload failed'));
    upload.controller.close();
    // A failed message would linger in the chat; the queue sends it again
    // on retry.
    final message = event['message'];
    final chatId = _savedMessagesChat;
    final id = message is Map ? (message['id'] as num?)?.toInt() : null;
    if (id != null && chatId != null) {
      unawaited(_request({
        '@type': 'deleteMessages',
        'chat_id': chatId,
        'message_ids': [id],
        'revoke': false,
      }).then<void>((_) {}, onError: (Object _) {}));
    }
  }

  // ---- Download -------------------------------------------------------------

  @override
  Stream<DownloadEvent> downloadFile(int messageId) {
    late final _Download download;
    final controller = StreamController<DownloadEvent>(
      onListen: () => _startDownload(messageId, download),
      onCancel: () => _cancelDownload(download),
    );
    download = _Download(controller);
    return controller.stream;
  }

  Future<void> _startDownload(int messageId, _Download download) async {
    try {
      final chatId = await _savedMessagesChatId();
      final message = await _request({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
      final saved = savedFileFromMessage(message);
      if (saved == null) throw const TgError(400, 'This message has no file');
      if (!download.open) return;
      final local = saved.localPath;
      if (local != null) {
        _finishDownload(download, local);
        return;
      }
      download.fileId = saved.fileId;
      _downloadsByFile[saved.fileId] = download;
      download.controller.add(DownloadProgress(0, saved.size));
      final file = await _request({
        '@type': 'downloadFile',
        'file_id': saved.fileId,
        'priority': 16,
        'offset': 0,
        'limit': 0,
        'synchronous': false,
      });
      _onFile(file);
    } catch (e) {
      final fileId = download.fileId;
      if (fileId != null) _downloadsByFile.remove(fileId);
      if (download.open) {
        download.finished = true;
        download.controller.addError(e);
        await download.controller.close();
      }
    }
  }

  void _finishDownload(_Download download, String path) {
    if (!download.open) return;
    download.finished = true;
    final fileId = download.fileId;
    if (fileId != null) _downloadsByFile.remove(fileId);
    download.controller.add(DownloadDone(path));
    download.controller.close();
  }

  void _cancelDownload(_Download download) {
    if (download.finished) return;
    download.finished = true;
    final fileId = download.fileId;
    if (fileId == null) return;
    _downloadsByFile.remove(fileId);
    unawaited(_request({
      '@type': 'cancelDownloadFile',
      'file_id': fileId,
      'only_if_pending': false,
    }).then<void>((_) {}, onError: (Object _) {}));
  }

  void _onFile(Map<String, dynamic> file) {
    final id = (file['id'] as num?)?.toInt();
    if (id == null) return;
    var total = (file['size'] as num?)?.toInt() ?? 0;
    if (total <= 0) total = (file['expected_size'] as num?)?.toInt() ?? 0;

    final upload = _uploadsByFile[id];
    final remote = file['remote'];
    if (upload != null && upload.open && remote is Map) {
      final sent = (remote['uploaded_size'] as num?)?.toInt() ?? 0;
      upload.controller.add(UploadProgress(sent, total));
    }

    final download = _downloadsByFile[id];
    final local = file['local'];
    if (download != null && download.open && local is Map) {
      final path = local['path'] as String? ?? '';
      if (local['is_downloading_completed'] == true && path.isNotEmpty) {
        _finishDownload(download, path);
      } else {
        final received = (local['downloaded_size'] as num?)?.toInt() ?? 0;
        download.controller.add(DownloadProgress(received, total));
      }
    }
  }

  // ---- Edit / delete --------------------------------------------------------

  @override
  Future<SavedFile> editCaption(int messageId, String caption) async {
    final chatId = await _savedMessagesChatId();
    final message = await _request({
      '@type': 'editMessageCaption',
      'chat_id': chatId,
      'message_id': messageId,
      'caption': {'@type': 'formattedText', 'text': caption},
    });
    final file = savedFileFromMessage(message);
    if (file == null) throw const TgError(400, 'This message has no file');
    return file;
  }

  @override
  Future<void> deleteMessages(List<int> messageIds) async {
    if (messageIds.isEmpty) return;
    final chatId = await _savedMessagesChatId();
    for (var i = 0; i < messageIds.length; i += 100) {
      await _request({
        '@type': 'deleteMessages',
        'chat_id': chatId,
        'message_ids': messageIds.sublist(
            i, i + 100 > messageIds.length ? messageIds.length : i + 100),
        'revoke': true,
      });
    }
  }

  void _failPending(Object error) {
    final pending = [..._pending.values];
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    final uploads = {..._uploadsByMessage.values, ..._uploadsByFile.values};
    _uploadsByMessage.clear();
    _uploadsByFile.clear();
    for (final upload in uploads) {
      if (upload.open) {
        upload.controller.addError(error);
        upload.controller.close();
      }
    }
    final downloads = [..._downloadsByFile.values];
    _downloadsByFile.clear();
    for (final download in downloads) {
      if (download.open) {
        download.finished = true;
        download.controller.addError(error);
        download.controller.close();
      }
    }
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
    _changes.close();
  }
}
