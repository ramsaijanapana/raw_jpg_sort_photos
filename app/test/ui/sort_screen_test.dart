import 'dart:io';
import 'dart:ui' show CheckedState;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/services/folder_access_service.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/ui/sort/folder_drawing.dart';
import 'package:photo_sorter/ui/sort/sort_outcome.dart';
import 'package:photo_sorter/ui/sort/sort_screen.dart';
import 'package:photo_sorter/ui/theme.dart';

import 'sort_support.dart';

/// Writes down which folders the screen wants to show in the file manager.
class _FakeAccess extends FolderAccessService {
  _FakeAccess(super.prefs, {this.works = true});

  final bool works;
  final revealed = <String>[];

  @override
  bool get canReveal => true;

  @override
  Future<bool> reveal(String path) async {
    revealed.add(path);
    return works;
  }
}

const _phone = Size(390, 844);

void main() {
  setUpAll(loadAppFonts);

  FilledButton mainButton(WidgetTester tester) =>
      tester.widget(find.byType(FilledButton));

  String mainLabel(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.byType(Text),
        ),
      )
      .data!;

  /// Whether the option with [title] is the chosen one, as a screen reader
  /// would say it.
  bool isChosen(WidgetTester tester, String title) {
    final option =
        find.ancestor(of: find.text(title), matching: find.byType(ListTile));
    final data = tester.getSemantics(option).getSemanticsData();
    expect(data.label, startsWith(title));
    return data.flagsCollection.isChecked == CheckedState.isTrue;
  }

  group('Before a folder is chosen', () {
    testWidgets('the button and everything around it ask for one',
        (tester) async {
      final container = await pumpApp(tester, sort: const SortUiState());
      await tester.tap(find.text('Choose folder'));
      await tester.tapAt(const Offset(120, 700));
      expect(fakeSortOf(container).asked, ['pickInput', 'pickInput']);
    });

    testWidgets('it says why the last one could not be used, until told to '
        'stop', (tester) async {
      final container = await pumpApp(
        tester,
        sort: situations['a folder that cannot be used'],
      );
      expect(
        find.textContaining('This folder can’t be read directly'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Dismiss'));
      expect(fakeSortOf(container).asked, ['dismissNotice']);
    });
  });

  group('Where the photos go', () {
    testWidgets('within the folder they are moved, and the button says so',
        (tester) async {
      final container =
          await pumpApp(tester, sort: situations['ready to move']);
      expect(isChosen(tester, 'In this folder'), isTrue);
      expect(isChosen(tester, 'In another folder'), isFalse);
      expect(find.text('86 files will be moved'), findsOneWidget);
      expect(mainLabel(tester), 'Move 86 files');

      await tester.tap(find.text('In another folder'));
      expect(fakeSortOf(container).asked, ['pickOutput']);
    });

    testWidgets('to another folder they are copied, and it can be changed',
        (tester) async {
      final container =
          await pumpApp(tester, sort: situations['ready to copy']);
      expect(isChosen(tester, 'In this folder'), isFalse);
      expect(isChosen(tester, 'In another folder'), isTrue);
      expect(find.text('86 files will be copied'), findsOneWidget);
      expect(mainLabel(tester), 'Copy 86 files');
      expect(find.text(backup), findsOneWidget);

      await tester.tap(find.byTooltip('Choose where the copies go'));
      await tester.tap(find.text('In this folder'));
      expect(fakeSortOf(container).asked, ['pickOutput', 'clearOutput']);
    });

    testWidgets('another destination leaves the drawing in place meanwhile',
        (tester) async {
      await pumpApp(
        tester,
        sort: situations['ready to copy']!.copyWith(planning: true),
      );
      expect(find.text('86 files will be copied'), findsOneWidget);
      expect(find.text('Looking through the folder'), findsNothing);
      // The names taken there are not known yet.
      expect(mainButton(tester).onPressed, isNull);
    });

    testWidgets('a destination that is gone can be changed or looked for again',
        (tester) async {
      final container = await pumpApp(
        tester,
        sort: situations['the drive for the copies gone'],
      );
      expect(find.text('“Photos” can’t be used'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.tap(find.byTooltip('Choose where the copies go'));
      await tester.tap(find.text('In this folder'));
      expect(
        fakeSortOf(container).asked,
        ['refresh', 'pickOutput', 'clearOutput'],
      );
    });
  });

  group('Options', () {
    testWidgets('appear only when they matter', (tester) async {
      final container = await pumpApp(
        tester,
        sort: const SortUiState(
          inputPath: shoot,
          plan: SortPlan(rawCount: 3, jpgCount: 1),
        ),
      );
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.textContaining('already taken'), findsNothing);

      fakeSortOf(container).show(
        const SortUiState(
          inputPath: shoot,
          plan: SortPlan(
            rawCount: 3,
            jpgCount: 1,
            sidecarCount: 1,
            nameClashes: 2,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Take 1 XMP edit along'), findsOneWidget);
      expect(find.text('2 names are already taken'), findsOneWidget);
    });

    testWidgets('decide about edits and taken names', (tester) async {
      final container = await pumpApp(
        tester,
        sort: const SortUiState(
          inputPath: shoot,
          plan: SortPlan(
            rawCount: 44,
            jpgCount: 42,
            sidecarCount: 2,
            nameClashes: 10,
          ),
        ),
      );
      expect(mainLabel(tester), 'Move up to 76 files');
      expect(find.bySemanticsLabel('RAW, up to 44 files'), findsOneWidget);
      expect(isChosen(tester, 'Leave those photos where they are'), isTrue);

      await tester.tap(find.text('Take 2 XMP edits along'));
      await tester.tap(find.text('Keep both and number the new one'));
      expect(fakeSortOf(container).asked, [
        'setIncludeSidecars false',
        'setOnConflict keepBoth',
      ]);
    });
  });

  group('The main button', () {
    testWidgets('starts the sort', (tester) async {
      final container =
          await pumpApp(tester, sort: situations['ready to move']);
      await tester.tap(find.text('Move 86 files'));
      expect(fakeSortOf(container).asked, ['start']);
    });

    testWidgets('waits for the count', (tester) async {
      await pumpApp(tester, sort: situations['counting']);
      expect(find.text('Looking through the folder'), findsOneWidget);
      expect(mainLabel(tester), 'Move photos');
      expect(mainButton(tester).onPressed, isNull);
    });

    testWidgets('has nothing to do in a folder without photos, and the screen '
        'says why', (tester) async {
      final container = await pumpApp(tester, sort: situations['no photos']);
      expect(mainLabel(tester), 'Nothing to sort');
      expect(mainButton(tester).onPressed, isNull);
      expect(find.text('No photos directly in this folder'), findsOneWidget);
      expect(find.text('12 other files'), findsOneWidget);

      await tester.tap(find.text('Choose another folder'));
      expect(fakeSortOf(container).asked, ['pickInput']);
    });

    testWidgets('compares when every name is taken, and promises no more',
        (tester) async {
      final container =
          await pumpApp(tester, sort: situations['ready to compare']);
      expect(find.text('No photos will be copied'), findsOneWidget);
      expect(
        find.bySemanticsLabel('RAW, 44 files to compare'),
        findsOneWidget,
      );
      await tester.tap(find.text('Compare 86 files'));
      expect(fakeSortOf(container).asked, ['start']);
    });

    testWidgets('goes on to the review when everything is sorted already',
        (tester) async {
      await pumpApp(tester, sort: situations['already sorted']);
      expect(find.text('Everything here is sorted'), findsOneWidget);
      expect(
        find.text('86 files are already in RAW and JPG.'),
        findsOneWidget,
      );
      expect(mainLabel(tester), 'Review these photos');
    });

    testWidgets('reads a folder again that could not be read', (tester) async {
      final container = await pumpApp(tester, sort: situations['unreadable']);
      expect(find.text('This folder can’t be read'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(fakeSortOf(container).asked, ['refresh']);
    });
  });

  testWidgets('a destination on a drive that is gone counts as another folder',
      (tester) async {
    final here = Directory.systemTemp.createTempSync('sort_');
    addTearDown(() => here.deleteSync(recursive: true));
    await pumpApp(
      tester,
      sort: SortUiState(
        inputPath: here.path,
        outputPath: p.join(here.path, 'unplugged', 'Photos'),
        plan: plan86,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(mainLabel(tester), 'Copy 86 files');
  });

  testWidgets('a problem is told beside what is on the screen, until told to '
      'stop', (tester) async {
    for (final size in [_phone, const Size(1100, 760)]) {
      for (final (situation, title) in [
        ('another folder that cannot be used', '86 files will be moved'),
        ('a bad drop after sorting', '86 files moved'),
      ]) {
        final container =
            await pumpApp(tester, size: size, sort: situations[situation]);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('This folder can’t be read directly.'),
          findsOneWidget,
        );
        expect(find.text(title), findsOneWidget);
        await tester.tap(find.byTooltip('Dismiss'));
        expect(fakeSortOf(container).asked, ['dismissNotice']);
      }
    }
  });

  group('While sorting', () {
    testWidgets('shows how far it is and locks everything else',
        (tester) async {
      final container = await pumpApp(tester, sort: situations['sorting']);
      expect(find.text('23 of 86'), findsOneWidget);
      expect(find.text('DSC04218.ARW'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        closeTo(22 / 86, 0.001),
      );

      expect(find.text('Change'), findsNothing);
      await tester.tap(find.text('In another folder'));
      await tester.tap(find.text('Take 2 XMP edits along'));
      expect(fakeSortOf(container).asked, isEmpty);
    });

    testWidgets('stops once, after the file it is at', (tester) async {
      final container = await pumpApp(tester, sort: situations['sorting']);
      await tester.tap(find.text('Stop'));
      await tester.pump();
      await tester.tap(find.text('Stopping after this file'));
      expect(fakeSortOf(container).asked, ['cancel']);
    });

    testWidgets('fills the drawing as the photos arrive', (tester) async {
      void expectIn(String raw, String jpg) {
        expect(find.bySemanticsLabel('RAW, $raw files'), findsOneWidget);
        expect(find.bySemanticsLabel('JPG, $jpg files'), findsOneWidget);
      }

      final container =
          await pumpApp(tester, sort: situations['getting ready']);
      final sort = fakeSortOf(container);
      expectIn('44', '42');
      sort.show(situations['sorting']!);
      await tester.pump();
      expect(find.text('23 of 86'), findsOneWidget);
      expectIn('11 of 44', '11 of 42');

      // What an earlier run did counts as well.
      sort.show(situations['carrying on']!);
      await tester.pump();
      expectIn('16 of 44', '15 of 42');

      // A copy comes across the photos of the earlier run once more.
      sort.show(
        SortUiState(
          phase: SortPhase.sorting,
          inputPath: shoot,
          outputPath: backup,
          plan: plan86,
          result: situations['disk full']!.result,
          progress: const SortProgress(
            current: 45,
            total: 86,
            fileName: 'DSC04229.ARW',
            rawsDone: 22,
            jpgsDone: 14,
          ),
        ),
      );
      await tester.pump();
      expectIn('22 of 44', '20 of 42');

      sort.show(situations['taking it back']!);
      await tester.pump();
      expectIn('29 of 44', '28 of 42');
    });

    testWidgets('leaves the rest of the screen alone', (tester) async {
      final container = await pumpApp(tester, sort: situations['sorting']);
      final before = tester.widget(find.byType(OutcomeWords));
      fakeSortOf(container).show(
        situations['sorting']!.copyWith(
          progress: const SortProgress(
            current: 24,
            total: 86,
            fileName: 'DSC04218.JPG',
          ),
        ),
      );
      await tester.pump();
      expect(find.text('24 of 86'), findsOneWidget);
      expect(tester.widget(find.byType(OutcomeWords)), same(before));
    });
  });

  group('Afterwards', () {
    testWidgets('says what went where, and nothing about what is not',
        (tester) async {
      await pumpApp(tester, sort: situations['moved']);
      expect(find.text('86 files moved'), findsOneWidget);
      expect(find.text('2 XMP edits went along with their photos.'), findsOneWidget);
      expect(find.bySemanticsLabel('RAW, 44 files'), findsOneWidget);
      expect(find.bySemanticsLabel('JPG, 42 files'), findsOneWidget);
      for (final word in ['still in', 'already', 'could not', 'numbered']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
    });

    testWidgets('tells apart photos that were there, that clash and that failed',
        (tester) async {
      await pumpApp(
        tester,
        size: const Size(1100, 1600),
        sort: situations['with trouble'],
      );
      expect(find.text('75 of 86 files moved'), findsOneWidget);
      expect(
        find.text('7 files are still in “Coast and forest”. Different photos '
            'already have their names in RAW and JPG.'),
        findsOneWidget,
      );
      expect(find.text('2 files could not be moved.'), findsOneWidget);
      expect(find.text('DSC04219.ARW'), findsOneWidget);
      expect(find.text('The file can’t be read'), findsOneWidget);
      expect(
        find.text('Some decisions to keep or skip may be missing.'),
        findsOneWidget,
      );
      expect(find.text(lostDecisions.reason), findsOneWidget);
      expect(
        find.textContaining('3 files got a numbered name'),
        findsOneWidget,
      );
      expect(
        find.textContaining('2 files were already in RAW or JPG.'),
        findsOneWidget,
      );
      // 38 moved, 1 that was there, 4 that clash and 1 that failed.
      expect(find.bySemanticsLabel('RAW, 39 of 44 files'), findsOneWidget);
    });

    testWidgets('keeps a long list short until asked', (tester) async {
      await pumpApp(
        tester,
        size: const Size(1100, 1600),
        sort: situations['with trouble'],
      );
      expect(find.text('DSC04212.ARW'), findsNothing);
      await tester.tap(find.text('Show all 7'));
      await tester.pump();
      expect(find.text('DSC04212.ARW'), findsOneWidget);
      await tester.tap(find.text('Show fewer'));
      await tester.pump();
      expect(find.text('DSC04212.ARW'), findsNothing);
    });

    testWidgets('brings photos in under numbered names, this once',
        (tester) async {
      final container =
          await pumpApp(tester, sort: situations['with trouble']);
      await tester.tap(find.text('Bring them in under numbered names'));
      expect(fakeSortOf(container).asked, ['start with keepBoth']);
    });

    testWidgets('edits that were left behind can still be moved',
        (tester) async {
      const plan = SortPlan(alreadySorted: 86, sidecarCount: 2);
      final container = await pumpApp(
        tester,
        sort: const SortUiState(
          inputPath: shoot,
          plan: plan,
          // Whatever is set for photos that are yet to be sorted.
          includeSidecars: false,
        ),
      );
      expect(find.text('2 XMP edits are left to sort'), findsOneWidget);
      expect(find.bySemanticsLabel('RAW and JPG, 86 files'), findsOneWidget);
      expect(find.text('Review these photos'), findsOneWidget);
      await tester.tap(find.text('Move 2 XMP edits'));
      expect(fakeSortOf(container).asked, ['start edits true']);

      SortUiState moved(int count, List<FileFailure> failures) => SortUiState(
            phase: SortPhase.done,
            inputPath: shoot,
            plan: plan,
            includeSidecars: false,
            result: SortResult(
              rawCount: 0,
              jpgCount: 0,
              skipped: 0,
              moved: true,
              outputPath: shoot,
              sidecarCount: count,
              moves: movesOf(count),
              failures: failures,
            ),
          );
      const locked =
          FileFailure(path: '$shoot/DSC04207.xmp', reason: 'It is locked');
      fakeSortOf(container).show(moved(1, [locked]));
      await tester.pump();
      expect(find.text('1 XMP edit moved'), findsOneWidget);
      expect(find.bySemanticsLabel('RAW and JPG, 86 files'), findsOneWidget);
      expect(find.text('1 file could not be moved.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(fakeSortOf(container).asked.last, 'start edits true');

      fakeSortOf(container).show(moved(2, []));
      await tester.pump();
      expect(find.text('2 XMP edits moved'), findsOneWidget);
      expect(find.textContaining('went along'), findsNothing);
      expect(mainLabel(tester), 'Review these photos');
    });

    testWidgets('keeps the report in view while it deals with the rest',
        (tester) async {
      final container = await pumpApp(tester, sort: situations['stopped']);
      expect(find.text('23 of 86 files moved'), findsOneWidget);
      expect(
        find.text('You stopped the sort. 63 files are still in '
            '“Coast and forest”.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Move the other 63 files'));
      expect(fakeSortOf(container).asked, ['start']);

      fakeSortOf(container).show(situations['carrying on']!);
      await tester.pump();
      expect(find.text('Moving photos'), findsOneWidget);
      expect(find.text('9 of 63'), findsOneWidget);
      expect(find.bySemanticsLabel('RAW, 16 of 44 files'), findsOneWidget);
    });

    testWidgets('on a phone, undo sits beside the main button', (tester) async {
      final container =
          await pumpApp(tester, size: _phone, sort: situations['moved']);
      await tester.tap(find.text('Undo'));
      expect(fakeSortOf(container).asked, ['undo']);
    });

    testWidgets('offers undo only when there is something to undo',
        (tester) async {
      final container = await pumpApp(tester, sort: situations['moved']);
      expect(find.text('Puts everything back where it was.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      expect(fakeSortOf(container).asked, ['undo']);

      fakeSortOf(container).show(situations['copied']!);
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('has one button for all that is left on a full disk',
        (tester) async {
      final container = await pumpApp(tester, sort: situations['disk full']);
      expect(
        find.textContaining('46 files were not copied yet.'),
        findsOneWidget,
      );
      expect(find.text('1 file could not be copied.'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(mainLabel(tester), 'Copy the other 46 files');
      await tester.tap(find.byType(FilledButton));
      expect(fakeSortOf(container).asked, ['start']);
    });

    testWidgets('shows the destination in the file manager', (tester) async {
      late _FakeAccess access;
      await pumpApp(
        tester,
        sort: situations['copied'],
        access: (prefs) => access = _FakeAccess(prefs),
      );
      await tester.tap(find.text('Show in file manager'));
      await tester.pump();
      expect(access.revealed, [backup]);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('says where the folder is when it cannot be shown',
        (tester) async {
      await pumpApp(
        tester,
        sort: situations['copied'],
        access: (prefs) => _FakeAccess(prefs, works: false),
      );
      await tester.tap(find.text('Show in file manager'));
      await tester.pump();
      expect(
        find.text('The folder could not be shown. It is at $backup.'),
        findsOneWidget,
      );
    });

    testWidgets('makes room for another folder', (tester) async {
      final container = await pumpApp(tester, sort: situations['moved']);
      await tester.tap(find.text('Sort another folder'));
      expect(fakeSortOf(container).asked, ['startOver']);
    });

    testWidgets('has nothing to review where nothing arrived', (tester) async {
      await pumpApp(tester, sort: situations['nothing got through']);
      expect(find.text('No photos were copied'), findsOneWidget);
      expect(find.text('Review these photos'), findsNothing);
      expect(mainLabel(tester), 'Sort another folder');
    });
  });

  testWidgets('the photos can be reviewed where they went', (tester) async {
    final here = Directory.systemTemp.createTempSync('sorted_');
    addTearDown(() => here.deleteSync(recursive: true));
    File(p.join(here.path, 'RAW', 'IMG_0001.ARW'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
    final container = await pumpApp(
      tester,
      sort: SortUiState(
        phase: SortPhase.done,
        inputPath: shoot,
        outputPath: here.path,
        plan: plan86,
        result: SortResult(
          rawCount: 1,
          jpgCount: 0,
          skipped: 0,
          moved: false,
          outputPath: here.path,
          total: 1,
        ),
      ),
    );

    await tester.runAsync(() async {
      await tester.tap(find.text('Review these photos'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(shellTabProvider), ShellTab.review);
    expect(container.read(cullControllerProvider).dir?.path, here.path);
    expect(container.read(cullControllerProvider).pairs, hasLength(1));
  });

  testWidgets('taking it back says how many files returned and which did not',
      (tester) async {
    final container = await pumpApp(tester, sort: situations['taken back']);
    expect(find.text('Everything is back where it was'), findsOneWidget);
    expect(find.textContaining('could not'), findsNothing);
    expect(mainLabel(tester), 'Move 86 files');

    fakeSortOf(container).show(situations['partly taken back']!);
    await tester.pump();
    expect(find.text('86 of 88 files are back where they were'), findsOneWidget);
    expect(find.text('2 files could not be put back.'), findsOneWidget);
    expect(find.text('DSC04210.ARW'), findsOneWidget);
    expect(
      find.text('Another file has taken its old place'),
      findsNWidgets(2),
    );
    expect(
      find.text('Some decisions to keep or skip may be missing.'),
      findsOneWidget,
    );
    expect(find.text(lostDecisions.reason), findsOneWidget);
  });

  for (final (name, size) in [
    ('a phone', _phone),
    ('the smallest window', const Size(720, 600)),
    ('a laptop', const Size(1100, 760)),
  ]) {
    testWidgets('a second click counts for nothing that has just appeared, on '
        '$name', (tester) async {
      final container =
          await pumpApp(tester, size: size, sort: situations['ready to move']);
      final sort = fakeSortOf(container);
      // What can be pressed on the Sort screen.
      final controls = find.descendant(
        of: find.byType(SortScreen),
        matching: find.byWidgetPredicate(
          (widget) => switch (widget) {
            ButtonStyleButton(:final enabled) => enabled,
            ListTile(:final onTap) => onTap != null,
            _ => false,
          },
        ),
      );

      for (final (next, label, meaning) in [
        ('sorting', 'Stop', 'cancel'),
        ('stopped', 'Move the other 63 files', 'start'),
        ('carrying on', 'Stop', 'cancel'),
        ('moved', 'Undo', 'undo'),
        ('taking it back', null, null),
        ('taken back', 'Move 86 files', 'start'),
      ]) {
        sort.show(situations[next]!);
        await tester.pump();
        for (var i = 0; i < 4; i++) {
          for (final control in controls.hitTestable().evaluate().toList()) {
            await tester.tap(find.byElementPredicate((e) => e == control));
          }
          await tester.pump(const Duration(milliseconds: 120));
        }
        expect(sort.asked, isEmpty, reason: next);
        expect(container.read(shellTabProvider), ShellTab.sort, reason: next);

        await tester.pump(const Duration(milliseconds: 20));
        if (label == null) continue;
        await tester.tap(find.text(label));
        expect(sort.asked, [meaning]);
        sort.asked.clear();
        // As long as it takes to find the next one.
        await tester.pump(const Duration(seconds: 1));
      }
    });
  }

  group('By keyboard', () {
    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      int times = 1,
    }) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }
    }

    testWidgets('a button that goes does not pass the next key on to another',
        (tester) async {
      final container = await pumpApp(tester, sort: const SortUiState());
      final sort = fakeSortOf(container);
      // Through the navigation, which is where the keyboard was before.
      await press(tester, LogicalKeyboardKey.tab, times: 4);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sort.asked, ['pickInput']);

      sort.show(situations['ready to move']!);
      await tester.pumpAndSettle();
      await tester.pump(doubleClickTime);
      await press(tester, LogicalKeyboardKey.enter);
      expect(container.read(shellTabProvider), ShellTab.sort);
      expect(sort.asked, ['pickInput']);

      // The way goes on with what is new: Change, the destination, the edits,
      // Move.
      await press(tester, LogicalKeyboardKey.tab, times: 4);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sort.asked, ['pickInput', 'start']);

      sort.show(situations['sorting']!);
      await tester.pumpAndSettle();
      await tester.pump(doubleClickTime);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sort.asked, ['pickInput', 'start']);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sort.asked, ['pickInput', 'start', 'cancel']);
    });

    testWidgets('options that are locked let go of it', (tester) async {
      final container =
          await pumpApp(tester, sort: situations['ready to move']);
      final sort = fakeSortOf(container);
      // Change, then the destination, there and back.
      await press(tester, LogicalKeyboardKey.tab, times: 2);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(sort.asked, ['pickOutput', 'clearOutput']);

      sort.show(situations['sorting']!);
      await tester.pump();
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(tester.takeException(), isNull);
      expect(sort.asked, ['pickOutput', 'clearOutput']);
    });

    testWidgets('Tab goes round the whole window', (tester) async {
      final container =
          await pumpApp(tester, sort: situations['ready to move']);
      final sort = fakeSortOf(container);
      // Change, the destination, the edits, Move, then Sort and Review in the
      // navigation.
      await press(tester, LogicalKeyboardKey.tab, times: 4);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sort.asked, ['start']);
      await press(tester, LogicalKeyboardKey.tab, times: 3);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sort.asked, ['start', 'pickInput']);

      await press(tester, LogicalKeyboardKey.tab, times: 5);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sort.asked, ['start', 'pickInput']);
      expect(container.read(shellTabProvider), ShellTab.review);
    });
  });

  testWidgets('everything keeps its place from the first look to the report',
      (tester) async {
    final copied = situations['copied']!;
    final stories = {
      'moving': [
        situations['counting']!,
        situations['ready to move']!,
        const SortUiState(
          inputPath: shoot,
          plan: plan86,
          includeSidecars: false,
        ),
        situations['sorting']!,
        situations['moved']!,
      ],
      'copying': [
        const SortUiState(
          inputPath: shoot,
          outputPath: backup,
          planning: true,
        ),
        situations['ready to copy']!,
        copied,
      ],
    };
    final container = await pumpApp(tester, sort: const SortUiState());
    for (final MapEntry(key: story, value: states) in stories.entries) {
      for (final (size, what) in [
        (const Size(1100, 760), find.byType(FolderDrawing)),
        (_phone, find.text('Where the photos go')),
      ]) {
        resizeWindow(tester, size);
        final places = <double>{};
        for (final state in states) {
          fakeSortOf(container).show(state);
          await tester.pumpAndSettle();
          if (what.evaluate().isNotEmpty) {
            places.add(tester.getTopLeft(what).dy);
          }
        }
        expect(places, hasLength(1), reason: '$story at ${size.width}');
      }
    }
  });

  testWidgets('news comes into view', (tester) async {
    final container = await pumpApp(
      tester,
      size: const Size(360, 640),
      sort: situations['sorting'],
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('Moving photos').hitTestable(), findsNothing);

    fakeSortOf(container).show(situations['with trouble']!);
    await tester.pumpAndSettle();
    expect(find.text('75 of 86 files moved').hitTestable(), findsOneWidget);
  });

  testWidgets('a dropped folder is taken, unless a sort is running',
      (tester) async {
    final here = Directory.systemTemp.createTempSync('dropped_');
    addTearDown(() => here.deleteSync(recursive: true));
    final container = await pumpApp(tester, sort: situations['moved']);
    await dropPath(tester, here.path, const Offset(600, 300));
    expect(fakeSortOf(container).asked, ['dropInput ${here.path}']);

    fakeSortOf(container)
      ..asked.clear()
      ..show(situations['sorting']!);
    await tester.pump();
    await dropPath(tester, here.path, const Offset(600, 300));
    expect(fakeSortOf(container).asked, isEmpty);
  });
}
