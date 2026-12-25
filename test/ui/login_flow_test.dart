import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/ui/desktop/desktop_home.dart';
import 'package:sanndrive/ui/desktop/desktop_login.dart';
import 'package:sanndrive/ui/mobile/mobile_home.dart';
import 'package:sanndrive/ui/mobile/mobile_login.dart';

import 'package:sanndrive/shared/models/drive_item.dart';

import '../support/app_harness.dart';
import '../support/fake_tdlib.dart';
import '../support/memory_drive_index.dart';

const layouts = TargetPlatformVariant(
    <TargetPlatform>{TargetPlatform.android, TargetPlatform.macOS});

bool get desktop => defaultTargetPlatform == TargetPlatform.macOS;

Finder get field => find.byKey(const ValueKey('login-field'));

void main() {
  testWidgets('signs in with phone, SMS code and two-step password',
      (tester) async {
    final td = FakeTdlib(password: 'hunter2', passwordHint: 'first pet');
    await pumpApp(tester, tdlib: td);

    expect(find.byType(desktop ? DesktopLogin : MobileLogin), findsOneWidget);
    expect(find.text('Sign in with Telegram'), findsOneWidget);
    expect(find.textContaining('demo'), findsNothing);

    await tester.enterText(field, '+1 555 000 1111');
    await tester.tap(find.text('Send code'));
    await settle(tester);

    expect(find.text('Enter the code'), findsOneWidget);
    expect(
        find.text('We sent the code by SMS to +15550001111.'), findsOneWidget);
    expect(find.textContaining('Call me with the code in'), findsOneWidget);
    expect(find.text('Not +15550001111? Change number'), findsOneWidget);

    await tester.enterText(field, '00000');
    await settle(tester);
    expect(find.text('That code isn\'t right. Check it and try again.'),
        findsOneWidget);

    // Five digits submit on their own.
    await tester.enterText(field, '12345');
    await settle(tester);

    expect(find.text('Two-step verification'), findsOneWidget);
    expect(find.textContaining('Hint: first pet'), findsOneWidget);
    await tester.enterText(field, 'hunter2');
    await tester.tap(find.text('Unlock'));
    await settle(tester);

    expect(find.byType(desktop ? DesktopHome : MobileHome), findsOneWidget);
    expect(
        td.sent('checkAuthenticationPassword').single['password'], 'hunter2');
  }, variant: layouts);

  testWidgets('resend becomes available after the timeout', (tester) async {
    final td = FakeTdlib()..codeTimeout = 75;
    var now = DateTime(2026, 12, 25, 10);
    await pumpApp(tester, tdlib: td, clock: () => now);
    await tester.enterText(field, '+15550001111');
    await tester.tap(find.text('Send code'));
    await settle(tester);
    expect(find.text('Call me with the code in 1:15'), findsOneWidget);

    now = now.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Call me with the code in 0:45'), findsOneWidget);

    now = now.add(const Duration(seconds: 46));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Call me with the code'));
    await settle(tester);
    expect(td.resends, 1);
    expect(find.text('Telegram is calling +15550001111 to tell you the code.'),
        findsOneWidget);
  });

  testWidgets('a returning user goes straight to the drive', (tester) async {
    await pumpApp(tester, tdlib: FakeTdlib(loggedIn: true));
    expect(find.byType(desktop ? DesktopHome : MobileHome), findsOneWidget);
    expect(find.text('Sign in with Telegram'), findsNothing);
  }, variant: layouts);

  testWidgets('changing the number goes back to the phone step',
      (tester) async {
    final td = FakeTdlib();
    await pumpApp(tester, tdlib: td);
    await tester.enterText(field, '+15550001111');
    await tester.tap(find.text('Send code'));
    await settle(tester);

    await tester.tap(find.text('Not +15550001111? Change number'));
    await settle(tester);
    expect(find.text('Sign in with Telegram'), findsOneWidget);
    expect(find.text('Back to the code'), findsOneWidget);

    await tester.enterText(field, '+15550002222');
    await tester.tap(find.text('Send code'));
    await settle(tester);
    expect(
        find.text('We sent the code by SMS to +15550002222.'), findsOneWidget);
  });

  testWidgets('signing out forgets the local drive index', (tester) async {
    final index = MemoryDriveIndex([
      DriveItem(
          id: 'tg-1',
          name: 'passport.pdf',
          ext: 'pdf',
          tgMessageId: 1,
          modified: DateTime(2026, 12, 1)),
    ]);
    final td = FakeTdlib(loggedIn: true);
    await pumpApp(tester, tdlib: td, index: index);
    expect(find.text('passport.pdf'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await settle(tester);
    await tester.tap(find.text('Sign out'));
    await settle(tester);

    expect(td.sent('logOut'), hasLength(1));
    expect(find.text('Sign in with Telegram'), findsOneWidget);
    expect(index.items, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
