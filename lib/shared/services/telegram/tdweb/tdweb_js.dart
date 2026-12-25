/// What [TdwebTransport] needs from the page: web/sanndrive_tdweb.js, which
/// wraps tdweb's TdClient. Everything crossing the boundary is JSON text, so
/// the transport stays plain Dart and tests can swap in a fake.
abstract interface class TdwebJs {
  /// Starts tdweb client [clientId] with [optionsJson] (tdweb TdClient
  /// options). Every update and answer for it arrives at [onEvent] as JSON
  /// text with `@client_id` set. Completes once tdweb is loaded.
  Future<void> create(int clientId, String optionsJson,
      void Function(String eventJson) onEvent);

  /// Sends one query. The answer, or a TDLib `error` with the same `@extra`,
  /// arrives at the client's `onEvent`.
  Future<void> send(int clientId, String queryJson);

  /// Offers a downloaded TDLib file to the user as a browser download.
  /// Completes with `{"@type":"ok"}` or a TDLib `error`, as JSON text.
  Future<String> saveFile(int clientId, int fileId, String fileName);

  /// Deletes tdweb's IndexedDB storage for [instanceName].
  Future<void> wipe(String instanceName);
}

/// Picked browser files travel through the upload queue as these
/// pseudo-paths: `browser-file:<key>/<name>`. The page swaps them for the
/// registered Blob before the query reaches tdweb.
const browserFileScheme = 'browser-file:';

String browserFilePath(String key, String name) =>
    '$browserFileScheme$key/$name';

/// Splits a [browserFilePath] into its blob key and file name, or returns
/// null when [path] is not one.
({String key, String name})? parseBrowserFilePath(String path) {
  if (!path.startsWith(browserFileScheme)) return null;
  final rest = path.substring(browserFileScheme.length);
  final slash = rest.indexOf('/');
  if (slash <= 0 || slash == rest.length - 1) return null;
  return (key: rest.substring(0, slash), name: rest.substring(slash + 1));
}
