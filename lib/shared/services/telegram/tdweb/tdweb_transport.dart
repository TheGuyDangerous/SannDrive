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
  final _internal = <String, Completer<Map<String, dynamic>>>{};
  final _downloads = <int, StreamController<double>>{};
  int _lastClientId = 0;
  int _internalSeq = 0;
  int _logVerbosityLevel = 1;

  // Queries the transport sends for itself (downloads) carry string extras
  // with this prefix; their answers never reach [events].
  static const _internalExtra = 'sanndrive-web:';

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
    final extra = event['@extra'];
    if (extra is String && extra.startsWith(_internalExtra)) {
      final completer = _internal.remove(extra);
      if (completer != null) {
        if (event['@type'] == 'error') {
          completer.completeError(tdErrorToException(event));
        } else {
          completer.complete(event);
        }
      }
      return;
    }
    if (event['@type'] == 'updateFile') _onFile(event['file']);
    if (!_events.isClosed) _events.add(event);
  }

  Future<Map<String, dynamic>> _query(
      int clientId, Map<String, dynamic> query) {
    final extra = '$_internalExtra${++_internalSeq}';
    final completer = Completer<Map<String, dynamic>>();
    _internal[extra] = completer;
    send(clientId, {...query, '@extra': extra});
    return completer.future;
  }

  void _onFile(Object? file) {
    if (file is! Map) return;
    final id = (file['id'] as num?)?.toInt();
    final progress = id == null ? null : _downloads[id];
    if (progress == null || progress.isClosed) return;
    var total = (file['size'] as num?)?.toDouble() ?? 0;
    if (total <= 0) total = (file['expected_size'] as num?)?.toDouble() ?? 0;
    final local = file['local'];
    final got =
        local is Map ? (local['downloaded_size'] as num?)?.toDouble() ?? 0 : 0;
    if (total > 0) progress.add((got / total).clamp(0.0, 1.0));
  }

  /// Downloads the document in Saved Messages message [messageId] with the
  /// newest client and hands it to the browser as [fileName]. Emits
  /// progress from 0 to 1, then closes; errors are TgError or
  /// FloodWaitException.
  Stream<double> downloadDocument({
    required int messageId,
    required String fileName,
  }) {
    final controller = StreamController<double>();
    _download(_lastClientId, messageId, fileName, controller);
    return controller.stream;
  }

  Future<void> _download(int clientId, int messageId, String fileName,
      StreamController<double> controller) async {
    int? fileId;
    try {
      if (clientId == 0) throw const TgError(0, 'Telegram is not running');
      final me = await _query(clientId, {'@type': 'getMe'});
      final chat = await _query(clientId, {
        '@type': 'createPrivateChat',
        'user_id': me['id'],
        'force': false,
      });
      final message = await _query(clientId, {
        '@type': 'getMessage',
        'chat_id': chat['id'],
        'message_id': messageId,
      });
      fileId = _documentFileId(message);
      if (fileId == null) {
        throw const TgError(0, 'This message has no file to download');
      }
      _downloads[fileId] = controller;
      controller.add(0.0);
      await _query(clientId, {
        '@type': 'downloadFile',
        'file_id': fileId,
        'priority': 32,
        'offset': 0,
        'limit': 0,
        'synchronous': true,
      });
      final saved = jsonDecode(await _js.saveFile(clientId, fileId, fileName));
      if (saved is Map<String, dynamic> && saved['@type'] == 'error') {
        throw tdErrorToException(saved);
      }
      if (!controller.isClosed) controller.add(1.0);
    } catch (e) {
      if (!controller.isClosed) controller.addError(e);
    } finally {
      if (fileId != null) _downloads.remove(fileId);
      if (!controller.isClosed) await controller.close();
    }
  }

  static int? _documentFileId(Map<String, dynamic> message) {
    final content = message['content'];
    if (content is! Map || content['@type'] != 'messageDocument') return null;
    final document = content['document'];
    final file = document is Map ? document['document'] : null;
    return file is Map ? (file['id'] as num?)?.toInt() : null;
  }

  /// Deletes TDLib's browser storage (database and downloaded files). Only
  /// while no client is open, as when the database key was lost.
  Future<void> wipeStorage() => _js.wipe(instanceName);
}
