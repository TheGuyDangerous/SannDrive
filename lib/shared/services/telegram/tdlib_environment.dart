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

abstract interface class TdlibEnvironment {
  Future<String> databaseDirectory();
  Future<String> filesDirectory();

  Future<String> databaseKey();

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

class SecureStorageUnavailable extends DatabaseKeyUnavailable {
  const SecureStorageUnavailable(super.cause);

  @override
  String toString() =>
      'SannDrive couldn\'t save its encryption key in the system keychain, '
      'so it won\'t keep your Telegram session on this device unencrypted. '
      'Unlock or set up the keychain (on Linux, a Secret Service keyring '
      'such as GNOME Keyring), then try again.';
}

abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class PlatformSecretStore implements SecretStore {
  const PlatformSecretStore([this._storage = defaultStorage]);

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

class DatabaseKeyStore {
  DatabaseKeyStore(this._secrets, {Random? random})
      : _random = random ?? Random.secure();

  final SecretStore _secrets;
  final Random _random;

  static const secretName = 'sanndrive.tdlib_database_key';

  static const storedFlag = 'tdlib_key_in_secure_storage';

  Future<String> load() async {
    final prefs = await SharedPreferences.getInstance();
    final hadKey = prefs.getBool(storedFlag) ?? false;

    String? existing;
    try {
      existing = await _secrets.read(secretName);
    } catch (e) {
      if (hadKey) throw DatabaseKeyUnavailable(e);
      throw SecureStorageUnavailable(e);
    }
    if (existing != null && existing.isNotEmpty) {
      if (!hadKey) await prefs.setBool(storedFlag, true);
      return existing;
    }

    final fresh = base64Encode(
        List<int>.generate(32, (_) => _random.nextInt(256), growable: false));
    String? stored;
    try {
      await _secrets.write(secretName, fresh);
      stored = await _secrets.read(secretName);
    } catch (e) {
      throw SecureStorageUnavailable(e);
    }
    if (stored != fresh) {
      throw SecureStorageUnavailable(
          StateError('the keychain did not keep the key'));
    }
    await prefs.setBool(storedFlag, true);
    return fresh;
  }
}

class AppTdlibEnvironment implements TdlibEnvironment {
  AppTdlibEnvironment({DatabaseKeyStore? keys})
      : _keys = keys ?? DatabaseKeyStore(const PlatformSecretStore());

  final DatabaseKeyStore _keys;
  Future<String>? _root;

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
