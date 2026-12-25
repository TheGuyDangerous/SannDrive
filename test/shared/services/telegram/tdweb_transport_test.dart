import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/services/telegram/credentials.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_client.dart';
import 'package:sanndrive/shared/services/telegram/tdweb/tdweb_js.dart';
import 'package:sanndrive/shared/services/telegram/tdweb/tdweb_transport.dart';
import 'package:sanndrive/shared/services/telegram/tg_client.dart';

import '../../../support/fake_tdlib.dart';
import '../../../support/wait.dart';

/// Stands in for web/sanndrive_tdweb.js: records what the transport asks
/// of the page and lets a test answer like tdweb would, as JSON text.
class FakePage implements TdwebJs {
  final creates = <(int, Json)>[];
  final sent = <(int, Json)>[];
  final saved = <(int, int, String)>[];
  final wiped = <String>[];
  final onEvent = <int, void Function(String)>{};
  final handlers = <String, Json? Function(Json query)>{};
  Object? createError;
  Json saveResult = {'@type': 'ok'};

  @override
  Future<void> create(int clientId, String optionsJson,
      void Function(String eventJson) onEvent) async {
    creates.add((clientId, jsonDecode(optionsJson) as Json));
    this.onEvent[clientId] = onEvent;
    if (createError != null) throw createError!;
  }

  @override
  Future<void> send(int clientId, String queryJson) async {
    final query = jsonDecode(queryJson) as Json;
    sent.add((clientId, query));
    final handler = handlers[query['@type']];
    if (handler == null) return;
    final answer = handler(query);
    if (answer == null) return;
    scheduleMicrotask(() => push(clientId, {
          ...answer,
          if (query.containsKey('@extra')) '@extra': query['@extra'],
        }));
  }

  @override
  Future<String> saveFile(int clientId, int fileId, String fileName) async {
    saved.add((clientId, fileId, fileName));
    return jsonEncode(saveResult);
  }

  @override
  Future<void> wipe(String instanceName) async => wiped.add(instanceName);

  void push(int clientId, Json event) =>
      onEvent[clientId]!(jsonEncode({...event, '@client_id': clientId}));

  List<Json> queries(String type) => [
        for (final (_, q) in sent)
          if (q['@type'] == type) q
      ];
}

/// The page with TDLib itself behind it: FakeTdlib plays Telegram, so the
/// real TdlibClient can run on TdwebTransport end to end.
class PageOverFakeTdlib implements TdwebJs {
  PageOverFakeTdlib(this.td) {
    td.events.listen((event) {
      final tdId = event['@client_id'];
      final pageId = _pageIds[tdId];
      final onEvent = pageId == null ? null : _onEvent[pageId];
      if (onEvent == null) return;
      onEvent(jsonEncode({...event, '@client_id': pageId}));
    });
  }

  final FakeTdlib td;
  final _tdIds = <int, int>{};
  final _pageIds = <int, int>{};
  final _onEvent = <int, void Function(String)>{};

  @override
  Future<void> create(int clientId, String optionsJson,
      void Function(String eventJson) onEvent) async {
    final tdId = td.createClientId();
    _tdIds[clientId] = tdId;
    _pageIds[tdId] = clientId;
    _onEvent[clientId] = onEvent;
  }

  @override
  Future<void> send(int clientId, String queryJson) async =>
      td.send(_tdIds[clientId]!, jsonDecode(queryJson) as Json);

  @override
  Future<String> saveFile(int clientId, int fileId, String fileName) async =>
      jsonEncode({'@type': 'ok'});

  @override
  Future<void> wipe(String instanceName) async {}
}

Json docMessage(int id, int fileId) => {
      '@type': 'message',
      'id': id,
      'content': {
        '@type': 'messageDocument',
        'document': {
          '@type': 'document',
          'file_name': 'a.pdf',
          'document': {'@type': 'file', 'id': fileId, 'size': 100},
        },
      },
    };

void savedMessages(FakePage page, {int fileId = 55}) {
  page.handlers['getMe'] = (_) => {'@type': 'user', 'id': 777};
  page.handlers['createPrivateChat'] =
      (q) => {'@type': 'chat', 'id': q['user_id']};
  page.handlers['getMessage'] = (q) => docMessage(q['message_id'], fileId);
  page.handlers['downloadFile'] = (q) => {'@type': 'file', 'id': fileId};
}

void main() {
  late FakePage page;
  late TdwebTransport transport;
  late List<Json> events;

  setUp(() {
    page = FakePage();
    transport = TdwebTransport(page);
    events = [];
    transport.events.listen(events.add);
  });

  group('as a TdTransport', () {
    test('each client id starts a tdweb client on the same instance', () {
      expect(transport.createClientId(), 1);
      expect(transport.createClientId(), 2);
      expect(page.creates.map((c) => c.$1), [1, 2]);
      for (final (_, options) in page.creates) {
        expect(options['instanceName'], 'sanndrive');
        expect(options['useDatabase'], isTrue);
      }
    });

    test('send passes the request through as JSON', () async {
      final id = transport.createClientId();
      transport.send(id, {
        '@type': 'setAuthenticationPhoneNumber',
        'phone_number': '+15550100',
        '@extra': 7,
      });
      await pumpEventQueue();
      final (clientId, query) = page.sent.single;
      expect(clientId, 1);
      expect(query, {
        '@type': 'setAuthenticationPhoneNumber',
        'phone_number': '+15550100',
        '@extra': 7,
      });
    });

    test('updates and answers arrive on events with their client id', () async {
      final id = transport.createClientId();
      page.push(id, {
        '@type': 'updateAuthorizationState',
        'authorization_state': {'@type': 'authorizationStateWaitPhoneNumber'},
      });
      page.push(id, {'@type': 'ok', '@extra': 3});
      await pumpEventQueue();
      expect(events, [
        {
          '@type': 'updateAuthorizationState',
          'authorization_state': {'@type': 'authorizationStateWaitPhoneNumber'},
          '@client_id': 1,
        },
        {'@type': 'ok', '@extra': 3, '@client_id': 1},
      ]);
    });

    test('ignores events that are not JSON objects', () async {
      final id = transport.createClientId();
      page.onEvent[id]!('not json');
      page.onEvent[id]!('[1, 2]');
      await pumpEventQueue();
      expect(events, isEmpty);
    });

    test('a failed tdweb start does not throw out of createClientId', () async {
      page.createError = StateError('no wasm');
      expect(transport.createClientId(), 1);
      await pumpEventQueue();
    });

    test('execute keeps the log level for the next client', () {
      expect(
        transport.execute(
            {'@type': 'setLogVerbosityLevel', 'new_verbosity_level': 3}),
        {'@type': 'ok'},
      );
      expect(
          transport.execute({'@type': 'getOption', 'name': 'version'}), isNull);
      transport.createClientId();
      expect(page.creates.single.$2['logVerbosityLevel'], 3);
    });

    test('wipeStorage clears the tdweb instance', () async {
      await transport.wipeStorage();
      expect(page.wiped, ['sanndrive']);
    });
  });

  group('downloads', () {
    test('fetch the document and hand it to the browser', () async {
      savedMessages(page);
      transport.createClientId();
      final progress = await transport
          .downloadDocument(messageId: 9, fileName: 'Report.pdf')
          .toList();

      expect(progress, [0.0, 1.0]);
      expect(page.queries('getMessage').single['chat_id'], 777);
      expect(page.queries('getMessage').single['message_id'], 9);
      final download = page.queries('downloadFile').single;
      expect(download['file_id'], 55);
      expect(download['synchronous'], isTrue);
      expect(page.saved, [(1, 55, 'Report.pdf')]);
      // The transport's own answers never reach TdlibClient.
      expect(events, isEmpty);
    });

    test('report progress from updateFile, which still reaches events',
        () async {
      savedMessages(page, fileId: 56);
      final release = Completer<void>();
      page.handlers['downloadFile'] = (q) {
        release.future.then((_) => page.push(1, {
              '@type': 'file',
              'id': 56,
              '@extra': q['@extra'],
            }));
        return null;
      };
      transport.createClientId();
      final progress = <double>[];
      final done = Completer<void>();
      transport
          .downloadDocument(messageId: 10, fileName: 'Clip.mp4')
          .listen(progress.add, onDone: done.complete);
      await waitUntil(() => page.queries('downloadFile').isNotEmpty);

      final update = {
        '@type': 'updateFile',
        'file': {
          '@type': 'file',
          'id': 56,
          'size': 400,
          'local': {'downloaded_size': 100},
        },
      };
      page.push(1, update);
      release.complete();
      await done.future;

      expect(progress, [0.0, 0.25, 1.0]);
      expect(events.single['@type'], 'updateFile');
    });

    test('use the newest client', () async {
      savedMessages(page);
      transport.createClientId();
      transport.createClientId();
      await transport
          .downloadDocument(messageId: 1, fileName: 'x.bin')
          .drain<void>();
      expect(page.sent.map((s) => s.$1).toSet(), {2});
    });

    test('fail clearly when the message has no document', () async {
      savedMessages(page);
      page.handlers['getMessage'] = (q) => {
            '@type': 'message',
            'id': q['message_id'],
            'content': {'@type': 'messageText'},
          };
      transport.createClientId();
      await expectLater(
        transport.downloadDocument(messageId: 3, fileName: 'x').drain<void>(),
        throwsA(isA<TgError>()),
      );
    });

    test('turn TDLib errors into exceptions', () async {
      savedMessages(page);
      page.handlers['downloadFile'] = (_) => {
            '@type': 'error',
            'code': 429,
            'message': 'Too Many Requests: retry after 8',
          };
      transport.createClientId();
      await expectLater(
        transport.downloadDocument(messageId: 3, fileName: 'x').drain<void>(),
        throwsA(
            isA<FloodWaitException>().having((e) => e.seconds, 'seconds', 8)),
      );
    });

    test('report a failed browser save', () async {
      savedMessages(page);
      page.saveResult = {
        '@type': 'error',
        'code': 400,
        'message': 'File is not loaded',
      };
      transport.createClientId();
      await expectLater(
        transport.downloadDocument(messageId: 3, fileName: 'x').drain<void>(),
        throwsA(isA<TgError>()),
      );
    });

    test('need a running client', () async {
      await expectLater(
        transport.downloadDocument(messageId: 3, fileName: 'x').drain<void>(),
        throwsA(isA<TgError>()),
      );
    });
  });

  group('browser file paths', () {
    test('round-trip key and name', () {
      final path = browserFilePath('file9', 'My file (1).tar.gz');
      expect(path, 'browser-file:file9/My file (1).tar.gz');
      final parsed = parseBrowserFilePath(path)!;
      expect(parsed.key, 'file9');
      expect(parsed.name, 'My file (1).tar.gz');
    });

    test('reject other paths', () {
      expect(parseBrowserFilePath('/tmp/a.txt'), isNull);
      expect(parseBrowserFilePath('browser-file:'), isNull);
      expect(parseBrowserFilePath('browser-file:/a.txt'), isNull);
      expect(parseBrowserFilePath('browser-file:key/'), isNull);
    });
  });

  group('TdlibClient on tdweb', () {
    const creds = TgCredentials(
        apiId: 123456, apiHash: '0123456789abcdef0123456789abcdef');

    test('logs in, uploads a picked file and survives logout', () async {
      final td = FakeTdlib(password: 'hunter2');
      td.handlers['getMe'] = (id, q) => {'@type': 'user', 'id': 777};
      td.handlers['createPrivateChat'] =
          (id, q) => {'@type': 'chat', 'id': q['user_id']};
      td.handlers['sendMessage'] = (id, q) => docMessage(-1, 42);
      final client = TdlibClient(
        transport: TdwebTransport(PageOverFakeTdlib(td)),
        credentials: creds,
        environment: FakeTdlibEnvironment(),
        retryDelay: const Duration(milliseconds: 1),
      );
      addTearDown(client.dispose);

      await client.start();
      await waitUntil(() => client.authState is AuthWaitPhone);
      expect(td.sent('setTdlibParameters').single['api_id'], 123456);

      await client.setPhoneNumber('+15550100');
      await waitUntil(() => client.authState is AuthWaitCode);
      await client.checkCode('12345');
      await waitUntil(() => client.authState is AuthWaitPassword);
      await client.checkPassword('hunter2');
      await waitUntil(() => client.authState is AuthReady);

      client
          .upload(browserFilePath('file1', 'a.pdf'))
          .listen((_) {}, onError: (Object _) {});
      await waitUntil(() => td.sent('sendMessage').isNotEmpty);
      final content =
          td.sent('sendMessage').single['input_message_content'] as Json;
      // The page swaps this path for the picked Blob (inputFileBlob).
      expect(content['document'], {
        '@type': 'inputFileLocal',
        'path': 'browser-file:file1/a.pdf',
      });

      await client.logOut();
      await waitUntil(() => client.authState is AuthWaitPhone);
      expect(td.lastClientId, 2);
    });
  });
}
