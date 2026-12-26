abstract interface class TdwebJs {
  Future<void> create(int clientId, String optionsJson,
      void Function(String eventJson) onEvent);

  Future<void> send(int clientId, String queryJson);

  Future<String> saveFile(int clientId, int fileId, String fileName);

  Future<void> wipe(String instanceName);
}

const browserFileScheme = 'browser-file:';

String browserFilePath(String key, String name) =>
    '$browserFileScheme$key/$name';

({String key, String name})? parseBrowserFilePath(String path) {
  if (!path.startsWith(browserFileScheme)) return null;
  final rest = path.substring(browserFileScheme.length);
  final slash = rest.indexOf('/');
  if (slash <= 0 || slash == rest.length - 1) return null;
  return (key: rest.substring(0, slash), name: rest.substring(slash + 1));
}
