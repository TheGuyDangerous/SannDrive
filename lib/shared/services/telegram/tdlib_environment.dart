import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/env.dart';
import 'td_transport_loader.dart';
import 'tdweb/tdweb_transport.dart';

/// Where TDLib keeps its data and how the app describes itself to Telegram.
abstract interface class TdlibEnvironment {
  Future<String> databaseDirectory();
  Future<String> filesDirectory();

  /// The base64 database encryption key; empty means unencrypted.
  ///
  /// Throws [DatabaseKeyUnavailable] when the key exists but the system
  /// keychain refuses to hand it out right now.
  Future<String> databaseKey();

  /// Deletes TDLib's database and files (used when the database can no
  /// longer be decrypted). The Telegram session must be logged in again.
  Future<void> wipeDatabase();

  String get deviceModel;
  String get systemVersion;
  String get systemLanguageCode;
  String get applicationVersion;
}

class DatabaseKeyUnavailable implements Exception {
  final Object cause;
  const DatabaseKeyUnavailable(this.cause);

  @override
  String toString() =>
      'Couldn\'t read SannDrive\'s encryption key from the system keychain.';
}

/// Minimal key-value view of the platform secure storage, so the key logic
/// can be tested without platform channels.
abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class PlatformSecretStore implements SecretStore {
  const PlatformSecretStore([this._storage = defaultStorage]);

  /// macOS uses the login keychain, not the data protection keychain: the
  /// latter needs the keychain-access-groups entitlement, which only apps
  /// signed by a development team may carry, and the DMG is ad-hoc signed.
  static const defaultStorage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Creates and keeps TDLib's `database_encryption_key` in the platform
/// secure storage (Keychain, Android Keystore, Windows Credential Manager,
/// libsecret).
class DatabaseKeyStore {
  DatabaseKeyStore(this._secrets, {Random? random})
      : _random = random ?? Random.secure();

  final SecretStore _secrets;
  final Random _random;

  static const secretName = 'sanndrive.tdlib_database_key';

  /// Set once a key has been stored, so a keychain that is merely locked is
  /// not mistaken for one that never had a key (which would reset TDLib).
  static const storedFlag = 'tdlib_key_in_secure_storage';

  Future<String> load() async {
    final prefs = await SharedPreferences.getInstance();
    final hadKey = prefs.getBool(storedFlag) ?? false;

    String? existing;
    try {
      existing = await _secrets.read(secretName);
    } catch (e) {
      if (hadKey) throw DatabaseKeyUnavailable(e);
      // No usable secure storage on this device: TDLib's database stays
      // unencrypted, as it was before keys existed.
      return '';
    }
    if (existing != null && existing.isNotEmpty) {
      if (!hadKey) await prefs.setBool(storedFlag, true);
      return existing;
    }

    final fresh = base64Encode(
        List<int>.generate(32, (_) => _random.nextInt(256), growable: false));
    try {
      await _secrets.write(secretName, fresh);
      // Some keychains report success without persisting (for example a
      // macOS build without the keychain entitlement).
      if (await _secrets.read(secretName) != fresh) return '';
    } catch (_) {
      return '';
    }
    await prefs.setBool(storedFlag, true);
    return fresh;
  }
}

/// The real environment: app-support directories, secure storage and the
/// current platform.
class AppTdlibEnvironment implements TdlibEnvironment {
  AppTdlibEnvironment({DatabaseKeyStore? keys})
      : _keys = keys ?? DatabaseKeyStore(const PlatformSecretStore());

  final DatabaseKeyStore _keys;
  Future<String>? _root;

  // In the browser tdweb replaces both directories with its own IndexedDB
  // file systems, so any name will do.
  Future<String> _rootDir() => _root ??= kIsWeb
      ? Future.value('')
      : getApplicationSupportDirectory().then((dir) => dir.path);

  @override
  Future<String> databaseDirectory() async => p.join(await _rootDir(), 'tdlib');

  @override
  Future<String> filesDirectory() async =>
      p.join(await _rootDir(), 'tdlib_files');

  @override
  Future<String> databaseKey() => _keys.load();

  @override
  Future<void> wipeDatabase() async {
    if (kIsWeb) {
      final transport = openTdTransport();
      if (transport is TdwebTransport) await transport.wipeStorage();
      return;
    }
    for (final path in [await databaseDirectory(), await filesDirectory()]) {
      final dir = Directory(path);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  @override
  String get deviceModel {
    if (kIsWeb) return 'Web browser';
    if (Platform.isAndroid) return 'Android device';
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isMacOS) return 'Mac';
    if (Platform.isWindows) return 'Windows PC';
    return 'Linux PC';
  }

  @override
  String get systemVersion => kIsWeb ? '' : Platform.operatingSystemVersion;

  @override
  String get systemLanguageCode {
    final code = PlatformDispatcher.instance.locale.languageCode;
    return code.isEmpty || code == 'und' ? 'en' : code;
  }

  @override
  String get applicationVersion => Env.appVersion;
}
