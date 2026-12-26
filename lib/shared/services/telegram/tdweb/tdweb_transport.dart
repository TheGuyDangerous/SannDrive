import 'dart:async';
import 'dart:convert';

import '../tdlib_client.dart' show tdErrorToException;
import '../td_transport.dart';
import '../tg_client.dart';
import 'tdweb_js.dart';

class TdwebTransport implements TdTransport {
  TdwebTransport(this._js, {this.instanceName = 'sanndrive'});

  final TdwebJs _js;
  final String instanceName;

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final _fileIdsByPath = <String, int>{};
  int _lastClientId = 0;
  int _logVerbosityLevel = 1;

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
        .catchError((Object _) {});
    return id;
  }

  @override
  void send(int clientId, Map<String, dynamic> request) {
    unawaited(_js.send(clientId, jsonEncode(request)));
  }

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

  void onEvent(Map<String, dynamic> event) {
    _rememberFiles(event);
    if (!_events.isClosed) _events.add(event);
  }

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

  Future<void> wipeStorage() => _js.wipe(instanceName);
}

Future<void> saveDownloadInBrowser(
    TdTransport? transport, String localPath, String fileName) {
  if (transport is! TdwebTransport) {
    return Future.error(
        const TgError(0, 'Browser downloads need the web version'));
  }
  return transport.saveDownloadedFile(localPath, fileName);
}
