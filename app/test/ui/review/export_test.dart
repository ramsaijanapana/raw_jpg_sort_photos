import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/export_controller.dart';

import 'harness.dart';

/// Lets a test hold the export at any step.
class _FakeExport extends ExportController {
  ({String folder, String destination, bool jpgs, bool sidecars})? started;
  bool stopped = false;

  @override
  Future<void> run({
    required String folder,
    required String destination,
    required bool includeJpgs,
    required bool includeSidecars,
  }) async {
    started = (
      folder: folder,
      destination: destination,
      jpgs: includeJpgs,
      sidecars: includeSidecars,
    );
    state = const ExportUiState(phase: ExportPhase.running);
  }

  @override
  void cancel() => stopped = true;

  void progress(int current, int total, String fileName) =>
      state = ExportUiState(
        phase: ExportPhase.running,
        progress:
            SortProgress(current: current, total: total, fileName: fileName),
      );

  void finish(ExportResult result, {int photos = 3}) => state = ExportUiState(
        phase: ExportPhase.done,
        result: result,
        photos: photos,
      );

  void fail(String message) =>
      state = ExportUiState(phase: ExportPhase.error, message: message);
}

const _copied = ExportResult(copied: 240, outputPath: '/photos/Selects');

void main() {
  setUpAll(loadAppFonts);

  final dialog = find.byType(AlertDialog);
  Finder inDialog(String text) =>
      find.descendant(of: dialog, matching: find.text(text));
  final start = find.text('Choose a folder and export');

  Future<(ReviewTester, _FakeExport)> open(
    WidgetTester tester, {
    Directory? folder,
    Size size = const Size(1100, 760),
    double textScale = 1,
    Map<String, Object> prefs = const {},
  }) async {
    final review = await ReviewTester.pump(
      tester,
      folder: folder ??
          makeShoot(5, decisions: {1: 'keep', 2: 'keep', 3: 'skip', 4: 'keep'}),
      size: size,
      textScale: textScale,
      prefs: prefs,
      overrides: [exportControllerProvider.overrideWith(_FakeExport.new)],
    );
    review.filePick.path = '/photos/Selects';
    // In two lines where there is little height.
    await tester.tap(find.textContaining(RegExp(r'^Export\s')));
    await review.settle();
    final export =
        review.container.read(exportControllerProvider.notifier) as _FakeExport;
    return (review, export);
  }

  testWidgets('copies what was chosen, and says so', (tester) async {
    final folder = makeShoot(4, jpgOnly: {3}, decisions: {
      1: 'keep',
      2: 'skip',
      3: 'keep',
    });
    File(p.join(folder.path, '${nameOf(1)}.xmp')).writeAsStringSync('<x/>');
    final destination = makeShoot(0);
    final review = await ReviewTester.pump(tester, folder: folder);
    review.filePick.path = destination.path;

    await tester.tap(find.text('Export 2 kept'));
    await review.settle();
    expect(inDialog('Export 2 kept photos'), findsOneWidget);
    await tester.tap(start);
    await review.catchUp(
      () =>
          review.container.read(exportControllerProvider).phase ==
          ExportPhase.done,
    );
    await review.settle();
    expect(inDialog('2 photos exported'), findsOneWidget);
    expect(
      inDialog('4 files copied to ${p.basename(destination.path)}'),
      findsOneWidget,
    );
    final copied = {
      for (final file in destination.listSync()) p.basename(file.path),
    };
    expect(copied, containsAll(['DSC0001.ARW', 'DSC0001.JPG', 'DSC0003.JPG']));
    expect(copied, isNot(contains('DSC0002.ARW')));

    await tester.tap(find.text('Show in file manager'));
    expect(review.folderAccess.revealed, [destination.path]);
    await tester.tap(find.text('Done'));
    await review.settle();
    expect(dialog, findsNothing);

    // And back to the photos.
    await review.press(LogicalKeyboardKey.end);
    await review.press(LogicalKeyboardKey.keyK);
    expect(review.decisionOn(4), CullFlag.keep);
  });

  testWidgets('a double click on the button opens it, and leaves it open',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(2, decisions: {1: 'keep'}),
    );
    final button = tester.getCenter(find.text('Export 1 kept'));
    await tester.tapAt(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tapAt(button);
    await review.settle();
    expect(dialog, findsOneWidget);
  });

  group('the choice', () {
    testWidgets('offers only what there is, and remembers it', (tester) async {
      final folder = makeShoot(4, jpgOnly: {3}, decisions: {
        1: 'keep',
        2: 'keep',
        3: 'keep',
      });
      for (final name in [nameOf(1), nameOf(4)]) {
        File(p.join(folder.path, '$name.xmp')).writeAsStringSync('<x/>');
      }
      var (review, export) = await open(tester, folder: folder);
      expect(inDialog('Export 3 kept photos'), findsOneWidget);
      expect(inDialog('2 files'), findsOneWidget, reason: 'matching JPGs');
      expect(
        inDialog('1 photo exists only as a JPG and is always copied.'),
        findsOneWidget,
      );
      // Which edits count as part of a photo is for the scanner to say.
      final edits = [
        for (final photo in review.state.pairs.take(3)) ...photo.sidecars,
      ].length;
      expect(
        find.text('Include the XMP edits'),
        edits == 0 ? findsNothing : findsOneWidget,
      );

      await tester.tap(find.text('Include the matching JPGs'));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await review.settle();
      expect(dialog, findsNothing);
      expect(export.started, isNull);

      await tester.tap(find.text('Export 3 kept'));
      await review.settle();
      final jpgs = tester.widget<Checkbox>(find.byType(Checkbox).first);
      expect(jpgs.value, isFalse);
      await tester.tap(start);
      await review.settle();
      expect(export.started!.folder, folder.path);
      expect(export.started!.destination, '/photos/Selects');
      expect(export.started!.jpgs, isFalse);
      expect(export.started!.sidecars, isTrue);
      expect(review.prefs.exportJpgs, isFalse);
    });

    testWidgets('has no options when there is nothing to choose',
        (tester) async {
      await open(
        tester,
        folder: makeShoot(2, rawOnly: {1}, jpgOnly: {2}, decisions: {
          1: 'keep',
          2: 'keep',
        }),
      );
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('stays when no folder was chosen, and says why one can’t be',
        (tester) async {
      final (review, export) = await open(tester);
      review.filePick.path = null;
      await tester.tap(start);
      await review.settle();
      expect(start, findsOneWidget);
      expect(export.started, isNull);

      review.filePick.warning = 'This folder can’t be read directly.';
      await tester.tap(start);
      await review.settle();
      expect(inDialog('This folder can’t be read directly.'), findsOneWidget);

      review.filePick
        ..warning = null
        ..path = '/photos/Selects';
      await tester.tap(start);
      await review.settle();
      expect(export.started, isNotNull);
    });

    testWidgets('works with the keyboard alone', (tester) async {
      final (review, export) = await open(tester);
      await review.press(LogicalKeyboardKey.enter);
      expect(export.started, isNotNull);
      export.finish(_copied);
      await review.settle();
      await review.press(LogicalKeyboardKey.enter);
      expect(dialog, findsNothing);
      expect(review.state.layout, ReviewLayout.single);
    });
  });

  testWidgets('a running export shows how far it is and can’t be lost',
      (tester) async {
    final (review, export) = await open(tester);
    await tester.tap(start);
    await review.settle();
    expect(inDialog('Exporting the kept photos'), findsOneWidget);
    LinearProgressIndicator bar() =>
        tester.widget(find.byType(LinearProgressIndicator));
    expect(bar().value, isNull);

    export.progress(1200, 2400, 'DSC0042.ARW');
    await tester.pump();
    expect(bar().value, 0.5);
    expect(inDialog('DSC0042.ARW'), findsOneWidget);
    expect(inDialog('1,200 of 2,400 files'), findsOneWidget);

    await tester.tapAt(const Offset(5, 5));
    await review.settle();
    await review.press(LogicalKeyboardKey.escape);
    expect(dialog, findsOneWidget);

    await tester.tap(find.text('Stop'));
    await review.settle();
    expect(export.stopped, isTrue);
    expect(inDialog('Stopping the export'), findsOneWidget);

    export.finish(
      const ExportResult(
        copied: 1201,
        outputPath: '/photos/Selects',
        cancelled: true,
      ),
    );
    await review.settle();
    expect(inDialog('The export was stopped'), findsOneWidget);
    expect(inDialog('1,201 files copied to Selects'), findsOneWidget);
    expect(find.textContaining('To copy the rest'), findsOneWidget);
  });

  group('the outcome', () {
    Future<ReviewTester> finish(
      WidgetTester tester,
      ExportResult result,
    ) async {
      final (review, export) = await open(tester);
      await tester.tap(start);
      await review.settle();
      export.finish(result);
      await review.settle();
      return review;
    }

    testWidgets('of a complete export closes with a click beside it',
        (tester) async {
      final review = await finish(tester, _copied);
      expect(inDialog('3 photos exported'), findsOneWidget);
      expect(inDialog('240 files copied to Selects'), findsOneWidget);
      expect(find.textContaining('could not be copied'), findsNothing);
      expect(find.textContaining('already'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await review.settle();
      expect(dialog, findsNothing);
    });

    testWidgets('names what was there already or got another name',
        (tester) async {
      await finish(
        tester,
        const ExportResult(
          copied: 1,
          outputPath: '/photos/Selects',
          alreadyThere: 1,
          renamed: 1,
        ),
      );
      expect(inDialog('1 file copied to Selects'), findsOneWidget);
      expect(inDialog('1 file was already there'), findsOneWidget);
      expect(
        inDialog(
          '1 photo got a number at the end of the name, because a different '
          'photo there has the same name',
        ),
        findsOneWidget,
      );
    });

    testWidgets('of a second export of the same photos', (tester) async {
      await finish(
        tester,
        const ExportResult(
          copied: 0,
          outputPath: '/photos/Selects',
          alreadyThere: 240,
        ),
      );
      expect(inDialog('Everything was already there'), findsOneWidget);
      expect(inDialog('240 files were already in Selects'), findsOneWidget);
      expect(find.textContaining('copied'), findsNothing);
    });

    testWidgets('names every file that is missing, and stays until it is read',
        (tester) async {
      final review = await finish(
        tester,
        ExportResult(
          copied: 236,
          outputPath: '/photos/Selects',
          failures: [
            for (final name in ['DSC0001.ARW', 'DSC0002.ARW', 'DSC0003.JPG'])
              FileFailure(
                path: '/shoot/$name',
                reason: 'The original is gone',
              ),
            const FileFailure(
              path: '/shoot/DSC0009.ARW',
              reason: 'The card could not be read',
            ),
          ],
        ),
      );
      expect(inDialog('Not everything was copied'), findsOneWidget);
      expect(inDialog('4 files could not be copied'), findsOneWidget);
      expect(inDialog('The original is gone'), findsOneWidget);
      expect(inDialog('DSC0001.ARW, DSC0002.ARW, DSC0003.JPG'), findsOneWidget);
      expect(inDialog('The card could not be read'), findsOneWidget);
      expect(inDialog('DSC0009.ARW'), findsOneWidget);

      await tester.tapAt(const Offset(5, 5));
      await review.settle();
      await review.press(LogicalKeyboardKey.escape);
      expect(dialog, findsOneWidget);
      await tester.tap(find.text('Done'));
      await review.settle();
      expect(dialog, findsNothing);
    });

    testWidgets('of a full disk says what stopped it', (tester) async {
      await finish(
        tester,
        const ExportResult(
          copied: 12,
          outputPath: '/photos/Selects',
          stoppedReason: 'The drive is full.',
        ),
      );
      expect(inDialog('The export was stopped'), findsOneWidget);
      expect(inDialog('The drive is full.'), findsOneWidget);
      expect(find.textContaining('To copy the rest'), findsOneWidget);
    });

    testWidgets('says so when the folder can’t be shown', (tester) async {
      final review = await finish(tester, _copied);
      review.folderAccess.fails = true;
      await tester.tap(find.text('Show in file manager'));
      await review.settle();
      expect(
        find.text(
          'The file manager could not be opened. The folder is at '
          '/photos/Selects',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await review.settle();
    });
  });

  testWidgets('an export that could not begin can be tried elsewhere',
      (tester) async {
    final (review, export) = await open(tester);
    await tester.tap(start);
    await review.settle();
    export.fail('Nothing was exported. The folder is read only.');
    await review.settle();
    expect(
      inDialog('Nothing was exported. The folder is read only.'),
      findsOneWidget,
    );
    export.started = null;
    review.filePick.path = '/photos/Elsewhere';
    await tester.tap(start);
    await review.settle();
    expect(export.started!.destination, '/photos/Elsewhere');

    // None of it is left the next time.
    export.finish(_copied);
    await review.settle();
    await tester.tap(find.text('Done'));
    await review.settle();
    await tester.tap(find.textContaining('Export '));
    await review.settle();
    expect(start, findsOneWidget);
    expect(find.textContaining('Nothing was exported'), findsNothing);
  });

  group('when another folder is open by the time a place was chosen', () {
    /// Asks for the photos kept in one folder. Before the answer gets there,
    /// [next] is open in its place.
    Future<ReviewTester> exportLate(WidgetTester tester, Directory next) async {
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(5, decisions: {1: 'keep', 2: 'keep', 4: 'keep'}),
      );
      await tester.tap(find.text('Export 3 kept'));
      await review.settle();
      await review.open(next);
      review.filePick.path = makeShoot(0).path;
      await tester.tap(start);
      await review.catchUp(
        () =>
            review.container.read(exportControllerProvider).phase ==
            ExportPhase.error,
      );
      await review.settle();
      expect(
        inDialog(
          'Nothing was exported. Another folder, “${p.basename(next.path)}”, '
          'has been opened in the meantime.',
        ),
        findsOneWidget,
      );
      expect(Directory(review.filePick.path!).listSync(), isEmpty);
      return review;
    }

    testWidgets('the dialog says so, and offers the photos of that one',
        (tester) async {
      final review = await exportLate(
        tester,
        makeShoot(4, jpgOnly: {1, 2, 3, 4}, decisions: {2: 'keep', 3: 'keep'}),
      );
      expect(inDialog('Export 2 kept photos'), findsOneWidget);
      await tester.tap(start);
      await review.catchUp(
        () =>
            review.container.read(exportControllerProvider).phase ==
            ExportPhase.done,
      );
      await review.settle();
      expect(inDialog('2 photos exported'), findsOneWidget);
      expect(
        [
          for (final file in Directory(review.filePick.path!).listSync())
            p.basename(file.path),
        ],
        unorderedEquals(['DSC0002.JPG', 'DSC0003.JPG']),
      );
    });

    testWidgets('it has nothing to offer when none is kept there',
        (tester) async {
      final review = await exportLate(tester, makeShoot(2));
      expect(inDialog('No kept photos yet'), findsOneWidget);
      expect(find.textContaining('Export 0'), findsNothing);
      expect(find.textContaining('Copies them'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(of: start, matching: find.byType(FilledButton)),
            )
            .enabled,
        isFalse,
      );
      await tester.tap(find.text('Cancel'));
      await review.settle();
      expect(dialog, findsNothing);
    });
  });

  testWidgets('an export that fails at once can be tried again',
      (tester) async {
    final folder = makeShoot(2, decisions: {1: 'keep'});
    final review = await ReviewTester.pump(tester, folder: folder);
    await tester.tap(find.text('Export 1 kept'));
    await review.settle();
    review.filePick.path = folder.path;
    // Faster than the screen, which never gets to show that it was running.
    await tester.runAsync(() async {
      await tester.tap(start);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await review.settle();
    expect(find.textContaining('You are reviewing the photos'), findsOneWidget);

    review.filePick.path = makeShoot(0).path;
    // With the keyboard, too.
    await review.press(LogicalKeyboardKey.enter);
    await review.catchUp(
      () =>
          review.container.read(exportControllerProvider).phase ==
          ExportPhase.done,
    );
    await review.settle();
    expect(inDialog('1 photo exported'), findsOneWidget);
  });

  testWidgets('the outcome is about the photos that were copied, whatever is '
      'open by then', (tester) async {
    final (review, export) = await open(tester);
    await tester.tap(start);
    await review.settle();
    await review.open(makeShoot(2, decisions: {1: 'keep'}));
    export.finish(_copied);
    await review.settle();
    expect(inDialog('3 photos exported'), findsOneWidget);
  });

  for (final (size, textScale) in [
    (const Size(320, 568), 1.3),
    (const Size(360, 640), 1.0),
    (const Size(360, 640), 1.3),
    (const Size(568, 320), 2.0),
    (const Size(720, 600), 1.3),
  ]) {
    testWidgets('fits at ${size.width.toInt()} px, text x$textScale',
        (tester) async {
      final (review, export) = await open(
        tester,
        folder: makeShoot(9, jpgOnly: {1, 2}, decisions: {
          for (var i = 1; i <= 9; i++) i: 'keep',
        }),
        size: size,
        textScale: textScale,
      );
      // Whatever overflows fails the test by itself.
      await tester.tap(start);
      await review.settle();
      export.progress(
        2400,
        2400,
        'A_VERY_LONG_NAME_THAT_A_CLIENT_CAME_UP_WITH_0001.ARW',
      );
      await review.settle();
      export.finish(
        ExportResult(
          copied: 2000,
          outputPath: '/photos/A very long name for a folder of selects',
          alreadyThere: 300,
          renamed: 40,
          stoppedReason: 'The drive is full. Make room on it and export again.',
          failures: [
            for (var i = 0; i < 100; i++)
              FileFailure(
                path: '/shoot/${nameOf(i)}.ARW',
                reason: 'The original could not be read',
              ),
          ],
        ),
      );
      await review.settle();
      expect(find.text('Done').hitTestable(), findsOneWidget);
    });
  }
}
