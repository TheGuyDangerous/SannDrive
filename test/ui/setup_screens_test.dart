import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/ui/common/setup_screens.dart';
import 'package:sanndrive/ui/mobile/mobile_home.dart';

import '../support/app_harness.dart';
import '../support/fake_tdlib.dart';

const customHash = 'fedcba9876543210fedcba9876543210';

void main() {
  testWidgets('a build without credentials explains itself, no demo mode',
      (tester) async {
    final td = FakeTdlib();
    await pumpApp(tester, tdlib: td, builtIn: null);

    expect(find.byType(NoCredentialsScreen), findsOneWidget);
    expect(find.text('This build has no Telegram app credentials'),
        findsOneWidget);
    expect(find.textContaining('--dart-define=TG_API_ID'), findsOneWidget);
    expect(find.textContaining('demo'), findsNothing);
    expect(td.requests, isEmpty, reason: 'TDLib must not start');
  });

  testWidgets('advanced: own api_id / api_hash unlock a credential-less build',
      (tester) async {
    final td = FakeTdlib();
    await pumpApp(tester, tdlib: td, builtIn: null);

    await tester.tap(find.text('Advanced: use your own api_id / api_hash'));
    await settle(tester);
    expect(find.text('In use: None'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('api-id-field')), '0');
    await tester.enterText(
        find.byKey(const ValueKey('api-hash-field')), customHash);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('api_id should be a positive number.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('api-id-field')), '999');
    await tester.tap(find.text('Save'));
    await settle(tester);

    expect(find.text('Sign in with Telegram'), findsOneWidget);
    final params = td.sent('setTdlibParameters').single;
    expect(params['api_id'], 999);
    expect(params['api_hash'], customHash);
  });

  testWidgets('without TDLib the missing engine is reported', (tester) async {
    await pumpApp(tester, engineAvailable: false);
    expect(find.byType(EngineUnavailableScreen), findsOneWidget);
    expect(find.text('Telegram engine missing'), findsOneWidget);
  });

  testWidgets('settings: switching credentials signs out first',
      (tester) async {
    final td = FakeTdlib(loggedIn: true);
    await pumpApp(tester, tdlib: td);
    expect(find.byType(MobileHome), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await settle(tester);
    expect(find.text('Built into this build'), findsOneWidget);
    expect(find.text('Sanni D'), findsOneWidget);
    expect(find.text('+15550001111'), findsWidgets);

    await tester.tap(find.text('App credentials'));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('api-id-field')), '31337');
    await tester.enterText(
        find.byKey(const ValueKey('api-hash-field')), customHash);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('Sign out to switch?'), findsOneWidget);
    await tester.tap(find.text('Sign out and switch'));
    await settle(tester);
    await settle(tester);

    expect(td.sent('logOut'), hasLength(1));
    expect(find.text('Sign in with Telegram'), findsOneWidget);
    expect(td.sent('setTdlibParameters').last['api_id'], 31337);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a signed-in drive starts empty instead of sample files',
      (tester) async {
    await pumpApp(tester, tdlib: FakeTdlib(loggedIn: true));
    expect(find.text('Your drive is empty'), findsOneWidget);
    expect(find.text('Aurora timelapse.mp4'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
