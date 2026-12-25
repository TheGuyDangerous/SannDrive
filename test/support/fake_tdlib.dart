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

  // ---- Saved Messages ------------------------------------------------------

  static const meId = 777000111;

  /// The account's Saved Messages, by message id.
  final saved = <int, Json>{};

  /// Messages of some other chat, which SannDrive must never read.
  final otherChatId = 424242;

  int _nextMessageId = 1000;
  int _nextFileId = 500;
  int _clock = 1766000000;

  /// Progress updates sent per upload / download.
  int transferSteps = 3;

  /// Leave uploads (or downloads) running until [finishTransfers].
  bool holdTransfers = false;

  /// The next upload fails with this TDLib error.
  Json? failNextUpload;

  final _held = <void Function()>[];

  /// Completes transfers held by [holdTransfers].
  void finishTransfers() {
    final held = [..._held];
    _held.clear();
    for (final f in held) {
      f();
    }
  }

  static Json formatted(String text) =>
      {'@type': 'formattedText', 'text': text};

  Json fileJson(int id, int size,
          {String path = '',
          bool downloaded = false,
          int downloadedSize = 0}) =>
      {
        '@type': 'file',
        'id': id,
        'size': size,
        'expected_size': size,
        'local': {
          '@type': 'localFile',
          'path': path,
          'is_downloading_completed': downloaded,
          'downloaded_size': downloaded ? size : downloadedSize,
        },
        'remote': {
          '@type': 'remoteFile',
          'id': 'remote-$id',
          'uploaded_size': size,
          'is_uploading_completed': true,
        },
      };

  /// A file message of [type] (`messageDocument`, `messagePhoto`,
  /// `messageVideo`, `messageAudio`, `messageVoiceNote`, `messageText`).
  Json fileMessage({
    int? id,
    String type = 'messageDocument',
    String fileName = 'file.bin',
    int size = 1000,
    String caption = '',
    int? chatId,
  }) {
    final messageId = id ?? _nextMessageId++;
    final file = fileJson(_nextFileId++, size);
    final Json content = switch (type) {
      'messagePhoto' => {
          '@type': type,
          'photo': {
            '@type': 'photo',
            'sizes': [
              {
                '@type': 'photoSize',
                'type': 'm',
                'photo': fileJson(_nextFileId++, 10),
                'width': 320,
                'height': 240,
              },
              {
                '@type': 'photoSize',
                'type': 'y',
                'photo': file,
                'width': 1280,
                'height': 960,
              },
            ],
          },
          'caption': formatted(caption),
        },
      'messageVideo' => {
          '@type': type,
          'video': {
            '@type': 'video',
            'file_name': fileName,
            'mime_type': 'video/mp4',
            'video': file,
          },
          'caption': formatted(caption),
        },
      'messageAudio' => {
          '@type': type,
          'audio': {
            '@type': 'audio',
            'file_name': fileName,
            'mime_type': 'audio/mpeg',
            'audio': file,
          },
          'caption': formatted(caption),
        },
      'messageVoiceNote' => {
          '@type': type,
          'voice_note': {
            '@type': 'voiceNote',
            'mime_type': 'audio/ogg',
            'voice': file,
          },
          'caption': formatted(caption),
        },
      'messageText' => {'@type': type, 'text': formatted(caption)},
      _ => {
          '@type': type,
          'document': {
            '@type': 'document',
            'file_name': fileName,
            'mime_type': 'application/octet-stream',
            'document': file,
          },
          'caption': formatted(caption),
        },
    };
    return {
      '@type': 'message',
      'id': messageId,
      'chat_id': chatId ?? meId,
      'date': _clock++,
      'content': content,
    };
  }

  /// Puts a message into Saved Messages (without telling the client).
  Json addSaved(Json message) {
    saved[message['id'] as int] = message;
    return message;
  }

  /// Another device saved a file: store it and send updateNewMessage.
  void externalAdd(Json message) {
    if (message['chat_id'] == meId) addSaved(message);
    emit(lastClientId, {'@type': 'updateNewMessage', 'message': message});
  }

  /// Another device deleted messages.
  void externalDelete(List<int> ids, {bool permanent = true}) {
    if (permanent) ids.forEach(saved.remove);
    emit(lastClientId, {
      '@type': 'updateDeleteMessages',
      'chat_id': meId,
      'message_ids': ids,
      'is_permanent': permanent,
      'from_cache': !permanent,
    });
  }

  /// Another device edited a caption.
  void externalCaption(int id, String caption) {
    final content = (saved[id]!['content'] as Map).cast<String, dynamic>();
    content['caption'] = formatted(caption);
    emit(lastClientId, {
      '@type': 'updateMessageContent',
      'chat_id': meId,
      'message_id': id,
      'new_content': content,
    });
  }

  static const _filterTypes = {
    'searchMessagesFilterDocument': {'messageDocument'},
    'searchMessagesFilterPhotoAndVideo': {'messagePhoto', 'messageVideo'},
    'searchMessagesFilterAudio': {'messageAudio'},
    'searchMessagesFilterVoiceNote': {'messageVoiceNote'},
    'searchMessagesFilterVideoNote': {'messageVideoNote'},
    'searchMessagesFilterAnimation': {'messageAnimation'},
  };

  static Json? _fileOf(Json message) {
    final content = message['content'] as Map;
    final media = content['document'] ??
        content['video'] ??
        content['audio'] ??
        content['voice_note'];
    if (media is Map) {
      final f = media['document'] ??
          media['video'] ??
          media['audio'] ??
          media['voice'];
      return (f as Map).cast<String, dynamic>();
    }
    final photo = content['photo'];
    if (photo is Map) {
      return ((photo['sizes'] as List).last['photo'] as Map)
          .cast<String, dynamic>();
    }
    return null;
  }

  Json? _messageWithFile(int fileId) {
    for (final m in saved.values) {
      if (_fileOf(m)?['id'] == fileId) return m;
    }
    return null;
  }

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
      case 'createPrivateChat':
        reply(clientId, request,
            {'@type': 'chat', 'id': request['user_id'], 'title': 'Sanni'});
      case 'searchChatMessages':
        if (request['chat_id'] != meId) {
          reply(clientId, request, {
            '@type': 'foundChatMessages',
            'messages': [],
            'next_from_message_id': 0
          });
          return;
        }
        final types = _filterTypes[(request['filter'] as Map?)?['@type']] ?? {};
        final from = request['from_message_id'] as int? ?? 0;
        final limit = request['limit'] as int? ?? 100;
        final matching = saved.values
            .where((m) => types.contains((m['content'] as Map)['@type']))
            .where((m) => from == 0 || (m['id'] as int) < from)
            .toList()
          ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
        final page = matching.take(limit).toList();
        reply(clientId, request, {
          '@type': 'foundChatMessages',
          'total_count': matching.length,
          'messages': page,
          'next_from_message_id': matching.length > limit ? page.last['id'] : 0,
        });
      case 'getMessage':
        final message = saved[request['message_id']];
        if (request['chat_id'] != meId || message == null) {
          error(clientId, request, 404, 'Not Found');
          return;
        }
        reply(clientId, request, message);
      case 'sendMessage':
        final input = request['input_message_content'] as Map;
        final path = (input['document'] as Map)['path'] as String;
        final caption = ((input['caption'] as Map?)?['text'] as String?) ?? '';
        final pending = fileMessage(
            fileName: path.split('/').last, size: 4000, caption: caption);
        pending['sending_state'] = {'@type': 'messageSendingStatePending'};
        reply(clientId, request, pending);
        emit(clientId, {'@type': 'updateNewMessage', 'message': pending});
        final file = _fileOf(pending)!;
        void finish() {
          final failure = failNextUpload;
          if (failure != null) {
            failNextUpload = null;
            emit(clientId, {
              '@type': 'updateMessageSendFailed',
              'message': {...pending, 'id': _nextMessageId++},
              'old_message_id': pending['id'],
              'error': {'@type': 'error', ...failure},
            });
            return;
          }
          final sent = {...pending, 'id': _nextMessageId++}
            ..remove('sending_state');
          saved[sent['id'] as int] = sent;
          emit(clientId, {
            '@type': 'updateMessageSendSucceeded',
            'message': sent,
            'old_message_id': pending['id'],
          });
        }

        for (var i = 1; i <= transferSteps; i++) {
          emit(clientId, {
            '@type': 'updateFile',
            'file': {
              ...file,
              'remote': {
                ...(file['remote'] as Map),
                'uploaded_size': (4000 * i / (transferSteps + 1)).round(),
                'is_uploading_completed': false,
              },
            },
          });
        }
        if (holdTransfers) {
          _held.add(finish);
        } else {
          finish();
        }
      case 'editMessageCaption':
        final message = saved[request['message_id']];
        if (message == null) {
          error(clientId, request, 400, 'MESSAGE_ID_INVALID');
          return;
        }
        final content = (message['content'] as Map).cast<String, dynamic>();
        content['caption'] = request['caption'];
        reply(clientId, request, message);
        emit(clientId, {
          '@type': 'updateMessageContent',
          'chat_id': meId,
          'message_id': message['id'],
          'new_content': content,
        });
      case 'deleteMessages':
        final ids = [
          for (final id in request['message_ids'] as List) id as int
        ];
        ids.forEach(saved.remove);
        _ok(clientId, request);
        emit(clientId, {
          '@type': 'updateDeleteMessages',
          'chat_id': request['chat_id'],
          'message_ids': ids,
          'is_permanent': true,
          'from_cache': false,
        });
      case 'downloadFile':
        final fileId = request['file_id'] as int;
        final message = _messageWithFile(fileId);
        if (message == null) {
          error(clientId, request, 400, 'FILE_ID_INVALID');
          return;
        }
        final file = _fileOf(message)!;
        final size = file['size'] as int;
        reply(clientId, request, fileJson(fileId, size));
        for (var i = 1; i <= transferSteps; i++) {
          emit(clientId, {
            '@type': 'updateFile',
            'file': fileJson(fileId, size,
                downloadedSize: (size * i / (transferSteps + 1)).round()),
          });
        }
        void finish() {
          final path = '/fake/tdlib_files/documents/file_$fileId';
          file['local'] =
              fileJson(fileId, size, path: path, downloaded: true)['local'];
          emit(clientId, {
            '@type': 'updateFile',
            'file': {...file}
          });
        }

        if (holdTransfers) {
          _held.add(finish);
        } else {
          finish();
        }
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
