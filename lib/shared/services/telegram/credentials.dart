import 'package:shared_preferences/shared_preferences.dart';

/// The Telegram *application* credentials (api_id / api_hash).
///
/// Every TDLib client identifies the app, not the user, with these. They
/// are registered once by the developer at my.telegram.org and shipped in
/// the build; end users only ever sign in with their phone number.
class TgCredentials {
  final int apiId;
  final String apiHash;

  const TgCredentials({required this.apiId, required this.apiHash});

  @override
  bool operator ==(Object other) =>
      other is TgCredentials &&
      other.apiId == apiId &&
      other.apiHash == apiHash;

  @override
  int get hashCode => Object.hash(apiId, apiHash);
}

enum CredentialsSource {
  /// Compiled in with `--dart-define=TG_API_ID=… --dart-define=TG_API_HASH=…`.
  builtIn,

  /// Entered under Settings → Advanced to override the built-in ones.
  custom,
}

int? parseApiId(String input) {
  final v = int.tryParse(input.trim());
  return (v == null || v <= 0) ? null : v;
}

bool isValidApiHash(String input) =>
    RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(input.trim());

/// Parses a raw api_id / api_hash pair; null unless both are valid.
TgCredentials? credentialsFrom(String apiId, String apiHash) {
  final id = parseApiId(apiId);
  if (id == null || !isValidApiHash(apiHash)) return null;
  return TgCredentials(apiId: id, apiHash: apiHash.trim());
}

/// Credentials injected at build time (GitHub Actions secrets TG_API_ID and
/// TG_API_HASH passed through --dart-define). Null in builds without them.
TgCredentials? builtInCredentials() => credentialsFrom(
      const String.fromEnvironment('TG_API_ID'),
      const String.fromEnvironment('TG_API_HASH'),
    );

/// The optional custom override, stored on the device.
class CredentialsStore {
  static const _idKey = 'tg_api_id';
  static const _hashKey = 'tg_api_hash';

  Future<TgCredentials?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getInt(_idKey);
      final hash = prefs.getString(_hashKey);
      if (id == null || id <= 0 || hash == null || !isValidApiHash(hash)) {
        return null;
      }
      return TgCredentials(apiId: id, apiHash: hash);
    } catch (_) {
      return null;
    }
  }

  Future<bool> get hasCredentials async => (await load()) != null;

  Future<void> save(TgCredentials creds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_idKey, creds.apiId);
    await prefs.setString(_hashKey, creds.apiHash);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_idKey);
    await prefs.remove(_hashKey);
  }
}
