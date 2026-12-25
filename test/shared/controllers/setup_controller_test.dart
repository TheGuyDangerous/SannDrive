import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/controllers/setup_controller.dart';
import 'package:sanndrive/shared/services/telegram/credentials.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/wait.dart';

const builtIn =
    TgCredentials(apiId: 111, apiHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
const custom =
    TgCredentials(apiId: 222, apiHash: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb');

Future<SetupController> load({
  TgCredentials? builtIn,
  bool engineAvailable = true,
}) async {
  final c = SetupController(CredentialsStore(),
      builtIn: builtIn, engineAvailable: engineAvailable);
  await waitUntil(() => c.state.stage != SetupStage.loading);
  return c;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('build credentials make the app ready', () async {
    final c = await load(builtIn: builtIn);
    expect(c.state.stage, SetupStage.ready);
    expect(c.state.credentials, builtIn);
    expect(c.state.source, CredentialsSource.builtIn);
    expect(c.state.hasBuiltIn, isTrue);
  });

  test('a build without credentials says so instead of running a demo',
      () async {
    final c = await load();
    expect(c.state.stage, SetupStage.noCredentials);
    expect(c.state.credentials, isNull);
    expect(c.state.source, isNull);
  });

  test('without TDLib the app reports the missing engine', () async {
    final c = await load(builtIn: builtIn, engineAvailable: false);
    expect(c.state.stage, SetupStage.engineUnavailable);
  });

  test('custom credentials override the built-in ones until cleared', () async {
    final c = await load(builtIn: builtIn);
    await c.saveCustomCredentials(custom);
    expect(c.state.credentials, custom);
    expect(c.state.source, CredentialsSource.custom);

    final reloaded = await load(builtIn: builtIn);
    expect(reloaded.state.credentials, custom);

    await c.clearCustomCredentials();
    expect(c.state.credentials, builtIn);
    expect(c.state.source, CredentialsSource.builtIn);
  });

  test('custom credentials make a credential-less build usable', () async {
    final c = await load();
    await c.saveCustomCredentials(custom);
    expect(c.state.stage, SetupStage.ready);
    await c.clearCustomCredentials();
    expect(c.state.stage, SetupStage.noCredentials);
  });

  group('credential parsing', () {
    test('accepts a positive api_id and a 32-hex api_hash', () {
      expect(parseApiId(' 42 '), 42);
      expect(parseApiId('0'), isNull);
      expect(parseApiId('-3'), isNull);
      expect(parseApiId('abc'), isNull);
      expect(isValidApiHash('0123456789abcdef0123456789ABCDEF'), isTrue);
      expect(isValidApiHash('too-short'), isFalse);

      expect(
          credentialsFrom('42', ' 0123456789abcdef0123456789abcdef '),
          const TgCredentials(
              apiId: 42, apiHash: '0123456789abcdef0123456789abcdef'));
      expect(credentialsFrom('', ''), isNull);
      expect(credentialsFrom('42', 'nope'), isNull);
    });

    test('this test build carries no credentials', () {
      expect(builtInCredentials(), isNull);
    });

    test('the store ignores a corrupted api_hash', () async {
      SharedPreferences.setMockInitialValues(
          {'tg_api_id': 5, 'tg_api_hash': 'not-hex'});
      expect(await CredentialsStore().load(), isNull);
    });
  });
}
