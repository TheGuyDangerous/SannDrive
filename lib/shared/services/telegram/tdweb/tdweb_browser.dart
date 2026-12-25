import 'dart:js_interop';

import '../td_transport.dart';
import 'tdweb_js.dart';
import 'tdweb_transport.dart';

/// The object web/sanndrive_tdweb.js puts on `window`.
@JS('sannTdweb')
external _SannTdweb? get _sannTdweb;

/// tdweb's UMD bundle (web/tdweb/tdweb.js), loaded by index.html.
@JS('tdweb')
external JSObject? get _tdwebBundle;

@JS('WebAssembly')
external JSObject? get _webAssembly;

@JS('Worker')
external JSObject? get _worker;

@JS('indexedDB')
external JSObject? get _indexedDb;

extension type _SannTdweb._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> create(JSNumber clientId, JSString scriptUrl,
      JSString optionsJson, JSFunction onEvent);
  external JSPromise<JSAny?> send(JSNumber clientId, JSString queryJson);
  external JSPromise<JSString> saveFile(
      JSNumber clientId, JSNumber fileId, JSString fileName);
  external JSPromise<JSAny?> wipe(JSString instanceName);
  external void putBlob(JSString key, JSObject blob);
  external JSPromise<JSAny?> putObjectUrl(JSString key, JSString url);
}

/// Whether this page can run tdweb: the bridge and tdweb.js are loaded and
/// the browser has WebAssembly, workers and IndexedDB.
bool tdwebSupported() =>
    _sannTdweb != null &&
    _tdwebBundle != null &&
    _webAssembly != null &&
    _worker != null &&
    _indexedDb != null;

/// [TdwebJs] backed by web/sanndrive_tdweb.js in this page.
class BrowserTdwebJs implements TdwebJs {
  BrowserTdwebJs({this.scriptUrl = 'tdweb/tdweb.js'});

  final String scriptUrl;

  _SannTdweb get _shim => _sannTdweb!;

  @override
  Future<void> create(int clientId, String optionsJson,
          void Function(String eventJson) onEvent) =>
      _shim
          .create(clientId.toJS, scriptUrl.toJS, optionsJson.toJS,
              ((JSString event) => onEvent(event.toDart)).toJS)
          .toDart;

  @override
  Future<void> send(int clientId, String queryJson) =>
      _shim.send(clientId.toJS, queryJson.toJS).toDart;

  @override
  Future<String> saveFile(int clientId, int fileId, String fileName) async =>
      (await _shim.saveFile(clientId.toJS, fileId.toJS, fileName.toJS).toDart)
          .toDart;

  @override
  Future<void> wipe(String instanceName) =>
      _shim.wipe(instanceName.toJS).toDart;
}

/// Registers a picked browser `File` so it can be uploaded through a
/// [browserFilePath] made from [key].
void putBrowserBlob(String key, JSObject blob) =>
    _sannTdweb?.putBlob(key.toJS, blob);

/// Registers the Blob behind an object URL (as drag and drop hands out)
/// under [key].
Future<void> putBrowserObjectUrl(String key, String url) async {
  final shim = _sannTdweb;
  if (shim == null) throw StateError('sanndrive_tdweb.js is not loaded');
  await shim.putObjectUrl(key.toJS, url.toJS).toDart;
}

TdwebTransport? _shared;

/// Entry point used through `td_transport_loader.dart` on the web: one
/// transport per page, or null when the browser can't run tdweb.
TdTransport? openTdTransport() {
  final existing = _shared;
  if (existing != null) return existing;
  if (!tdwebSupported()) return null;
  return _shared = TdwebTransport(BrowserTdwebJs());
}
