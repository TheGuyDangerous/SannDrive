import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/theme/app_theme.dart';
import 'package:sanndrive/ui/common/setup_screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_harness.dart';
import '../support/fake_tdlib.dart';

/// Pumps [screen] on an iPhone-sized viewport, the main audience of the web
/// app (https://drive.sannnidhya.in).
Future<void> pumpOnPhone(WidgetTester tester, Widget screen) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(theme: AppTheme.dark, home: screen),
  ));
  await settle(tester);
}

void main() {
  testWidgets('the web no-credentials screen explains the site, not downloads',
      (tester) async {
    await pumpOnPhone(tester, const NoCredentialsScreen(forWeb: true));

    expect(find.text('This build has no Telegram app credentials'),
        findsOneWidget);
    expect(find.textContaining('version of the web app was built'),
        findsOneWidget);
    expect(find.textContaining('flutter build web'), findsOneWidget);
    expect(find.textContaining('--dart-define=TG_API_HASH'), findsOneWidget);
    expect(find.textContaining('download'), findsNothing);
    expect(tester.takeException(), isNull);

    // The advanced override works the same as in the apps.
    await tester.tap(find.text('Advanced: use your own api_id / api_hash'));
    await settle(tester);
    expect(find.byKey(const ValueKey('api-id-field')), findsOneWidget);
  });

  testWidgets('native builds keep pointing at the official releases',
      (tester) async {
    await pumpOnPhone(tester, const NoCredentialsScreen(forWeb: false));
    expect(
        find.textContaining('Official releases include them'), findsOneWidget);
    expect(find.textContaining('flutter build <target>'), findsOneWidget);
  });

  testWidgets('a browser that cannot run tdweb is told what it lacks',
      (tester) async {
    await pumpOnPhone(tester, const EngineUnavailableScreen(forWeb: true));
    expect(find.text('This browser can\'t run Telegram'), findsOneWidget);
    expect(find.textContaining('WebAssembly'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on an iPhone layout a credential-less build stops before TDLib',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final td = FakeTdlib();
    await pumpApp(tester, tdlib: td, builtIn: null);

    expect(find.byType(NoCredentialsScreen), findsOneWidget);
    expect(td.requests, isEmpty, reason: 'TDLib must not start');
    debugDefaultTargetPlatformOverride = null;
  });
}
