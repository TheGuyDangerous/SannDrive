import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/services/drive/drive_caption.dart';

import '../support/app_harness.dart';
import '../support/fake_tdlib.dart';

String captionOf(FakeTdlib td, int id) =>
    ((td.saved[id]!['content'] as Map)['caption'] as Map)['text'] as String;

FakeTdlib driveWith(void Function(FakeTdlib td) fill) {
  final td = FakeTdlib(loggedIn: true);
  fill(td);
  return td;
}

void main() {
  group('desktop', () {
    const desktop =
        TargetPlatformVariant(<TargetPlatform>{TargetPlatform.macOS});

    testWidgets('shows Saved Messages as folders and files', (tester) async {
      final td = driveWith((td) {
        td.addSaved(td.fileMessage(
            fileName: 'IMG.pdf',
            caption: '#sanndrive Passport.pdf\n📁 IDs\n#travel'));
        td.addSaved(td.fileMessage(
            fileName: 'notes.txt', caption: '#sanndrive notes.txt'));
        td.addSaved(td.fileMessage(type: 'messageText', caption: 'not a file'));
      });
      await pumpApp(tester, tdlib: td);

      expect(find.text('IDs'), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('not a file'), findsNothing);

      // Select the folder and open it with Enter.
      await tester.tap(find.text('IDs'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.textContaining('Passport.pdf'), findsOneWidget);
      expect(find.textContaining('#travel'), findsOneWidget);
    }, variant: desktop);

    testWidgets('rename and delete go to Telegram', (tester) async {
      late int id;
      final td = driveWith((td) {
        id = td.addSaved(td.fileMessage(
            fileName: 'draft.txt',
            caption: '#sanndrive draft.txt'))['id'] as int;
      });
      await pumpApp(tester, tdlib: td);

      await tester.tap(find.text('draft.txt'), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text('Rename'));
      await settle(tester);
      await tester.enterText(
          find.byKey(const ValueKey('prompt-field')), 'final.txt');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await settle(tester);

      expect(DriveCaption.parse(captionOf(td, id)).name, 'final.txt');
      expect(find.text('final.txt'), findsOneWidget);

      await tester.tap(find.text('final.txt'), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Delete “final.txt”?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await settle(tester);

      expect(td.saved, isEmpty);
      expect(find.text('final.txt'), findsNothing);
    }, variant: desktop);

    testWidgets('a new folder appears and files added elsewhere show up live',
        (tester) async {
      final td = FakeTdlib(loggedIn: true);
      await pumpApp(tester, tdlib: td);

      await tester.tap(find.text('Add'));
      await settle(tester);
      await tester.tap(find.text('New folder'));
      await settle(tester);
      await tester.enterText(
          find.byKey(const ValueKey('prompt-field')), 'Projects');
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await settle(tester);
      expect(find.text('Projects'), findsOneWidget);

      td.externalAdd(td.fileMessage(
          fileName: 'from-phone.jpg', caption: '#sanndrive from-phone.jpg'));
      await settle(tester);
      expect(find.text('from-phone.jpg'), findsOneWidget);
    }, variant: desktop);

    testWidgets('Storage shows real totals', (tester) async {
      final td = driveWith((td) {
        td.addSaved(td.fileMessage(
            fileName: 'a.mp4', size: 2048, caption: '#sanndrive a.mp4'));
        td.addSaved(td.fileMessage(
            fileName: 'b.pdf', size: 1024, caption: '#sanndrive b.pdf'));
      });
      await pumpApp(tester, tdlib: td);
      await tester.tap(find.text('Storage'));
      await settle(tester);
      expect(find.text('3.0 KB'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1 file · 2.0 KB'), findsOneWidget);
    }, variant: desktop);
  });

  group('phone', () {
    const phone =
        TargetPlatformVariant(<TargetPlatform>{TargetPlatform.android});

    testWidgets('item actions: tags and move', (tester) async {
      late int id;
      final td = driveWith((td) {
        id = td.addSaved(td.fileMessage(
            fileName: 'bill.pdf', caption: '#sanndrive bill.pdf'))['id'] as int;
        td.addSaved(td.fileMessage(
            fileName: 'x.txt', caption: '#sanndrive x.txt\n📁 Bills'));
      });
      await pumpApp(tester, tdlib: td);
      expect(find.text('Bills'), findsOneWidget);

      await tester.tap(find.byTooltip('More').last);
      await settle(tester);
      await tester.tap(find.text('Tags'));
      await settle(tester);
      await tester.enterText(
          find.byKey(const ValueKey('prompt-field')), '#home, power');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
      expect(DriveCaption.parse(captionOf(td, id)).tags, ['home', 'power']);
      expect(find.textContaining('#home #power'), findsOneWidget);

      await tester.tap(find.byTooltip('More').last);
      await settle(tester);
      await tester.tap(find.text('Move to…'));
      await settle(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Bills'));
      await settle(tester);
      expect(DriveCaption.parse(captionOf(td, id)).folder, ['Bills']);
      expect(find.text('bill.pdf'), findsNothing);
    }, variant: phone);

    testWidgets('Photos and Recent list real files', (tester) async {
      final td = driveWith((td) {
        td.addSaved(td.fileMessage(type: 'messagePhoto', caption: 'beach'));
        td.addSaved(
            td.fileMessage(fileName: 'doc.pdf', caption: '#sanndrive doc.pdf'));
      });
      await pumpApp(tester, tdlib: td);

      await tester.tap(find.text('Photos'));
      await settle(tester);
      expect(find.textContaining('Photo '), findsOneWidget);
      expect(find.text('doc.pdf'), findsNothing);

      await tester.tap(find.text('Recent'));
      await settle(tester);
      expect(find.text('doc.pdf'), findsOneWidget);
    }, variant: phone);
  });
}
