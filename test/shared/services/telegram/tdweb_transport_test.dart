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
  final saved = <(int, int, String)>[];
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
  Future<String> saveFile(int clientId, int fileId, String fileName) async {
    saved.add((clientId, fileId, fileName));
    return jsonEncode({'@type': 'ok'});
  }

  @override
  Future<void> wipe(String instanceName) async {}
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

  group('saving downloads in the browser', () {
    Json file(int id, String path) => {
          '@type': 'file',
          'id': id,
          'size': 100,
          'local': {'path': path, 'is_downloading_completed': true},
        };

    test('reads the file back by the id TDLib gave its path', () async {
      final id = transport.createClientId();
      page.push(
          id, {'@type': 'updateFile', 'file': file(55, '/tdlib/f/a.pdf')});
      await pumpEventQueue();
      await transport.saveDownloadedFile('/tdlib/f/a.pdf', 'Report.pdf');
      expect(page.saved, [(1, 55, 'Report.pdf')]);
      // The update still reaches TdlibClient.
      expect(events.single['@type'], 'updateFile');
    });

    test('finds files nested in answers, such as a message', () async {
      final id = transport.createClientId();
      page.push(id, {
        '@type': 'message',
        'id': 9,
        'content': {
          '@type': 'messageDocument',
          'document': {'@type': 'document', 'document': file(56, '/tdlib/b')},
        },
        '@extra': 4,
      });
      await pumpEventQueue();
      await transport.saveDownloadedFile('/tdlib/b', 'b.bin');
      expect(page.saved.single.$2, 56);
    });

    test('uses the newest client', () async {
      transport.createClientId();
      final second = transport.createClientId();
      page.push(second, {'@type': 'updateFile', 'file': file(57, '/c')});
      await pumpEventQueue();
      await transport.saveDownloadedFile('/c', 'c');
      expect(page.saved.single.$1, 2);
    });

    test('refuses paths TDLib never reported', () async {
      transport.createClientId();
      await expectLater(transport.saveDownloadedFile('/unknown', 'x'),
          throwsA(isA<TgError>()));
      expect(page.saved, isEmpty);
    });

    test('reports a failed browser save', () async {
      final id = transport.createClientId();
      page.push(id, {'@type': 'updateFile', 'file': file(58, '/d')});
      await pumpEventQueue();
      page.saveResult = {
        '@type': 'error',
        'code': 400,
        'message': 'File is not loaded',
      };
      await expectLater(
          transport.saveDownloadedFile('/d', 'd'), throwsA(isA<TgError>()));
    });

    test('saveDownloadInBrowser needs the tdweb transport', () async {
      await expectLater(saveDownloadInBrowser(FakeTdlib(), '/x', 'x'),
          throwsA(isA<TgError>()));
      await expectLater(
          saveDownloadInBrowser(null, '/x', 'x'), throwsA(isA<TgError>()));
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

    test('logs in, uploads a picked file, downloads it and logs out', () async {
      final td = FakeTdlib(password: 'hunter2');
      final page = PageOverFakeTdlib(td);
      final transport = TdwebTransport(page);
      final client = TdlibClient(
        transport: transport,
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

      final uploaded = await client
          .uploadFile(browserFilePath('file1', 'a.pdf'), caption: '')
          .firstWhere((e) => e is UploadDone) as UploadDone;
      final content =
          td.sent('sendMessage').single['input_message_content'] as Json;
      // The page swaps this path for the picked Blob (inputFileBlob).
      expect(content['document'], {
        '@type': 'inputFileLocal',
        'path': 'browser-file:file1/a.pdf',
      });

      final done = await client
          .downloadFile(uploaded.file.messageId)
          .firstWhere((e) => e is DownloadDone) as DownloadDone;
      await transport.saveDownloadedFile(done.path, 'a.pdf');
      expect(page.saved.single.$3, 'a.pdf');
      expect(page.saved.single.$2, uploaded.file.fileId);

      await client.logOut();
      await waitUntil(() => client.authState is AuthWaitPhone);
      expect(td.lastClientId, 2);
    });
  });
}
