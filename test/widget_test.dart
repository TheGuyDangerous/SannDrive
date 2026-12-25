import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/app.dart';

import 'support/app_harness.dart';

void main() {
  testWidgets('Boots into the app shell', (tester) async {
    await pumpApp(tester);
    expect(find.byType(SannDriveApp), findsOneWidget);
    expect(find.byType(RootGate), findsOneWidget);
  });
}
