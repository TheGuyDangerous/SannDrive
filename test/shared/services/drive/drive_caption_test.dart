import 'package:flutter_test/flutter_test.dart';
import 'package:sanndrive/shared/services/drive/drive_caption.dart';

void main() {
  group('DriveCaption.parse', () {
    test('reads name, folder and tags after the marker', () {
      final c = DriveCaption.parse('Scanned at the bank\n'
          '#sanndrive Tax statement 2026.pdf\n'
          '📁 Documents / Taxes\n'
          '#tax #y2026');
      expect(c.name, 'Tax statement 2026.pdf');
      expect(c.folder, ['Documents', 'Taxes']);
      expect(c.tags, ['tax', 'y2026']);
      expect(c.note, 'Scanned at the bank');
    });

    test('accepts the v1 one-line format and folder: lines', () {
      expect(DriveCaption.parse('#sanndrive notes.txt').name, 'notes.txt');
      expect(DriveCaption.parse('#sanndrive').name, isNull);
      expect(
          DriveCaption.parse('#SannDrive x\nfolder: A/B').folder, ['A', 'B']);
    });

    test('captions from other apps keep their text and hashtags', () {
      final c = DriveCaption.parse('Receipt for the #laptop #work purchase');
      expect(c.name, isNull);
      expect(c.folder, isEmpty);
      expect(c.tags, ['laptop', 'work']);
      expect(c.note, 'Receipt for the #laptop #work purchase');
      expect(DriveCaption.parse(null).isEmpty, isTrue);
    });

    test('a #sanndrivex hashtag is not the marker', () {
      final c = DriveCaption.parse('#sanndrivex hello');
      expect(c.name, isNull);
      expect(c.tags, ['sanndrivex']);
    });

    test('tags are unicode and de-duplicated case-insensitively', () {
      final c = DriveCaption.parse('#sanndrive a\n#Работа #работа #日本 #a_b');
      expect(c.tags, ['Работа', '日本', 'a_b']);
    });
  });

  group('DriveCaption.format', () {
    test('round-trips through parse', () {
      const c = DriveCaption(
        name: 'Plan.pdf',
        folder: ['Work', 'Q1 2027'],
        tags: ['plan', 'q1'],
        note: 'Draft from Monday',
      );
      final text = c.format();
      expect(text,
          'Draft from Monday\n#sanndrive Plan.pdf\n📁 Work/Q1 2027\n#plan #q1');
      final back = DriveCaption.parse(text);
      expect(back.name, c.name);
      expect(back.folder, c.folder);
      expect(back.tags, c.tags);
      expect(back.note, c.note);
    });

    test('a root file without tags is just the marker line', () {
      expect(const DriveCaption(name: 'a.txt').format(), '#sanndrive a.txt');
    });

    test('drops the note before exceeding Telegram\'s caption limit', () {
      final c = DriveCaption(name: 'a.txt', note: 'x' * 2000);
      expect(c.format(), '#sanndrive a.txt');
    });
  });

  test('parseTags reads user input', () {
    expect(DriveCaption.parseTags('#tax, 2026  work #bad-tag #sanndrive'),
        ['tax', '2026', 'work']);
    expect(DriveCaption.parsePath(' / A//B / '), ['A', 'B']);
  });
}
