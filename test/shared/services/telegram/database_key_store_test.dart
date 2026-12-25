import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/services/telegram/tdlib_environment.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory secure storage that can be made to fail or to drop writes.
class FakeSecretStore implements SecretStore {
  final values = <String, String>{};
  bool failing = false;
  bool dropWrites = false;

  @override
  Future<String?> read(String key) async {
    if (failing) throw StateError('keychain locked');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (failing) throw StateError('keychain locked');
    if (!dropWrites) values[key] = value;
  }
}

void main() {
  late FakeSecretStore secrets;
  late DatabaseKeyStore keys;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secrets = FakeSecretStore();
    keys = DatabaseKeyStore(secrets);
  });

  test('creates a random 32-byte key once and keeps returning it', () async {
    final first = await keys.load();
    expect(base64Decode(first), hasLength(32));
    expect(secrets.values[DatabaseKeyStore.secretName], first);
    expect(await keys.load(), first);
    expect(await DatabaseKeyStore(secrets).load(), first);
    expect(await keys.load(),
        isNot(await DatabaseKeyStore(FakeSecretStore()).load()));
  });

  test('without usable secure storage the database stays unencrypted',
      () async {
    secrets.failing = true;
    expect(await keys.load(), '');
  });

  test('storage that silently drops writes is treated as unusable', () async {
    secrets.dropWrites = true;
    expect(await keys.load(), '');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(DatabaseKeyStore.storedFlag), isNull);
  });

  test('macOS keeps the key in the login keychain, which ad-hoc builds can use',
      () {
    final options = PlatformSecretStore.defaultStorage.mOptions as MacOsOptions;
    expect(options.usesDataProtectionKeychain, isFalse);
  });

  test('a locked keychain after a key was stored is an error, not a reset',
      () async {
    await keys.load();
    secrets.failing = true;
    await expectLater(keys.load(), throwsA(isA<DatabaseKeyUnavailable>()));
  });

  test('a key that disappeared is replaced (TDLib then resets itself)',
      () async {
    final first = await keys.load();
    secrets.values.clear();
    final second = await keys.load();
    expect(second, isNot(first));
    expect(base64Decode(second), hasLength(32));
  });
}
