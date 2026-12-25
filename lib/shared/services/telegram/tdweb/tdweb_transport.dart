import 'dart:async';
import 'dart:convert';

import '../tdlib_client.dart' show tdErrorToException;
import '../td_transport.dart';
import '../tg_client.dart';
import 'tdweb_js.dart';

/// [TdTransport] for the browser on top of tdweb, TDLib's official
/// WebAssembly build. tdweb runs TDLib in a web worker and keeps its
/// database and downloaded files in IndexedDB.
///
/// tdweb has no client ids; each [createClientId] starts a new tdweb
/// TdClient under the same [instanceName], so TDLib's data survives reloads
/// and a logout's close/reopen. tdweb lets one tab own an instance at a
/// time and closes the older one.
class TdwebTransport implements TdTransport {
  TdwebTransport(this._js, {this.instanceName = 'sanndrive'});

  final TdwebJs _js;
  final String instanceName;

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final _fileIdsByPath = <String, int>{};
  int _lastClientId = 0;
  int _logVerbosityLevel = 1;

  /// tdweb TdClient options for new clients.
  Map<String, Object?> get clientOptions => {
        'instanceName': instanceName,
        'jsLogVerbosityLevel': 'warning',
        'logVerbosityLevel': _logVerbosityLevel,
        'useDatabase': true,
      };

  @override
  int createClientId() {
    final id = ++_lastClientId;
    _js
        .create(id, jsonEncode(clientOptions), _onEventJson)
        .catchError((Object _) {
      // Queries to this client come back as errors from the page.
    });
    return id;
  }

  @override
  void send(int clientId, Map<String, dynamic> request) {
    unawaited(_js.send(clientId, jsonEncode(request)));
  }

  /// tdweb has no synchronous execute: TDLib lives in a worker. The log
  /// level is remembered for the next client; everything else returns null.
  @override
  Map<String, dynamic>? execute(Map<String, dynamic> request) {
    if (request['@type'] == 'setLogVerbosityLevel') {
      final level = request['new_verbosity_level'];
      if (level is int) _logVerbosityLevel = level;
      return const {'@type': 'ok'};
    }
    return null;
  }

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  void _onEventJson(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    onEvent(decoded);
  }

  /// Routes one event from the page. Public for tests.
  void onEvent(Map<String, dynamic> event) {
    _rememberFiles(event);
    if (!_events.isClosed) _events.add(event);
  }

  // TdlibClient reports a finished download by its local path, but tdweb
  // reads files back by id, so remember which id each path belongs to.
  void _rememberFiles(Object? value) {
    if (value is List) {
      for (final v in value) {
        _rememberFiles(v);
      }
    } else if (value is Map) {
      if (value['@type'] == 'file') {
        final id = (value['id'] as num?)?.toInt();
        final local = value['local'];
        final path = local is Map ? local['path'] : null;
        if (id != null && path is String && path.isNotEmpty) {
          _fileIdsByPath[path] = id;
        }
        return;
      }
      for (final v in value.values) {
        if (v is Map || v is List) _rememberFiles(v);
      }
    }
  }

  /// Hands a file TDLib finished downloading (TgClient.downloadFile's
  /// path) to the browser as a normal download named [fileName].
  Future<void> saveDownloadedFile(String localPath, String fileName) async {
    final fileId = _fileIdsByPath[localPath];
    if (fileId == null || _lastClientId == 0) {
      throw const TgError(0, 'This file isn\'t downloaded in this browser');
    }
    final saved =
        jsonDecode(await _js.saveFile(_lastClientId, fileId, fileName));
    if (saved is Map<String, dynamic> && saved['@type'] == 'error') {
      throw tdErrorToException(saved);
    }
  }

  /// Deletes TDLib's browser storage (database and downloaded files). Only
  /// while no client is open, as when the database key was lost.
  Future<void> wipeStorage() => _js.wipe(instanceName);
}

/// On the web, hands a finished download ([localPath] from
/// TgClient.downloadFile) to the browser. Throws when [transport] isn't
/// tdweb's or the file can't be read back.
Future<void> saveDownloadInBrowser(
    TdTransport? transport, String localPath, String fileName) {
  if (transport is! TdwebTransport) {
    return Future.error(
        const TgError(0, 'Browser downloads need the web version'));
  }
  return transport.saveDownloadedFile(localPath, fileName);
}
