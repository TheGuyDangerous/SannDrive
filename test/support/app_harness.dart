import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/app.dart';
import 'package:sanndrive/shared/controllers/auth_controller.dart';
import 'package:sanndrive/shared/controllers/drive_controller.dart';
import 'package:sanndrive/shared/controllers/setup_controller.dart';
import 'package:sanndrive/shared/core/clock.dart';
import 'package:sanndrive/shared/services/telegram/credentials.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sanndrive/shared/services/index/drive_index.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_tdlib.dart';

const testCredentials =
    TgCredentials(apiId: 4242, apiHash: '0123456789abcdef0123456789abcdef');

/// A real drive index in memory. The FFI factory without an isolate keeps
/// SQLite inside the fake-async zone of testWidgets.
DriveIndex testIndex() {
  sqfliteFfiInit();
  return DriveIndex(
      factory: databaseFactoryFfiNoIsolate, dbPath: inMemoryDatabasePath);
}

/// Pumps the whole app over a [FakeTdlib], with an in-memory drive index.
Future<void> pumpApp(
  WidgetTester tester, {
  FakeTdlib? tdlib,
  TgCredentials? builtIn = testCredentials,
  bool engineAvailable = true,
  DriveIndex? index,
  Map<String, Object> prefs = const {},
  DateTime Function()? clock,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final td = tdlib ?? FakeTdlib();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      tdTransportProvider.overrideWithValue(engineAvailable ? td : null),
      builtInCredentialsProvider.overrideWithValue(builtIn),
      tdlibEnvironmentProvider.overrideWithValue(FakeTdlibEnvironment()),
      driveIndexProvider.overrideWithValue(index ?? testIndex()),
      if (clock != null) clockProvider.overrideWithValue(clock),
    ],
    child: const SannDriveApp(),
  ));
  await settle(tester);
}

/// Lets microtasks, streams and the 300 ms screen transitions run without
/// waiting for infinite animations (spinners) to stop.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump(const Duration(milliseconds: 400));
}
