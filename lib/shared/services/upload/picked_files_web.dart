import 'dart:async';
import 'dart:js_interop';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:web/web.dart' as web;

import '../telegram/tdweb/tdweb_browser.dart';
import '../telegram/tdweb/tdweb_js.dart';

final _sizes = <String, int>{};
var _seq = 0;

String _register(String name, int size) {
  final key = 'file${++_seq}';
  _sizes[key] = size;
  return key;
}

/// Opens the browser's file picker. Each picked file is registered with the
/// tdweb bridge and comes back as a [browserFilePath] for the upload queue.
Future<List<String>> pickUploadPaths() {
  final done = Completer<List<String>>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = true
    ..style.display = 'none';

  void finish(List<String> paths) {
    if (!done.isCompleted) done.complete(paths);
    input.remove();
  }

  input.addEventListener(
    'change',
    ((web.Event _) {
      final files = input.files;
      final paths = <String>[];
      if (files != null) {
        for (var i = 0; i < files.length; i++) {
          final file = files.item(i);
          if (file == null) continue;
          final key = _register(file.name, file.size);
          putBrowserBlob(key, file);
          paths.add(browserFilePath(key, file.name));
        }
      }
      finish(paths);
    }).toJS,
  );
  input.addEventListener('cancel', ((web.Event _) => finish(const [])).toJS);
  // Some mobile browsers only open pickers that are in the document.
  web.document.body?.append(input);
  input.click();
  return done.future;
}

/// Registers files dropped onto the page (desktop_drop hands out object
/// URLs) and returns their [browserFilePath]s.
Future<List<String>> droppedUploadPaths(DropDoneDetails detail) async {
  final paths = <String>[];
  for (final f in detail.files) {
    try {
      final key = _register(f.name, await f.length());
      await putBrowserObjectUrl(key, f.path);
      paths.add(browserFilePath(key, f.name));
    } catch (_) {
      // A dropped folder or an unreadable file: skip it.
    }
  }
  return paths;
}

/// Size in bytes of a file from [pickUploadPaths] or [droppedUploadPaths].
int localFileSize(String path) {
  final picked = parseBrowserFilePath(path);
  return picked == null ? 0 : _sizes[picked.key] ?? 0;
}
