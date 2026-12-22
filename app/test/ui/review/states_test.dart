import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/stage.dart';
import 'package:photo_sorter/ui/widgets/folder_drop_target.dart';

import 'harness.dart';

void main() {
  setUpAll(loadAppFonts);

  Future<void> openMenu(ReviewTester review) async {
    await review.tester.tap(find.byIcon(Icons.arrow_drop_down));
    await review.settle();
  }

  Future<void> chooseFromMenu(ReviewTester review, String label) async {
    await openMenu(review);
    await review.tester.tap(find.text(label));
    await review.settle();
  }

  group('with nothing open', () {
    testWidgets('the main action is to open a folder', (tester) async {
      final folder = makeShoot(3);
      final review = await ReviewTester.pump(tester);
      expect(find.text('Open a folder to start reviewing'), findsOneWidget);
      expect(find.text('Recent folders'), findsNothing);

      review.filePick.path = folder.path;
      final open = find.widgetWithText(FilledButton, 'Open a folder');
      expect(tester.getSize(open).height, greaterThanOrEqualTo(48));
      await tester.tap(open);
      await review.opened(folder);
      expect(find.byType(Stage), findsOneWidget);
    });

    testWidgets('closing the folder window changes nothing', (tester) async {
      final review = await ReviewTester.pump(tester);
      await tester.tap(find.text('Open a folder'));
      await review.settle();
      expect(find.text('Open a folder to start reviewing'), findsOneWidget);
      expect(review.state.loading, isFalse);
    });

    testWidgets('the last folder is resumed at the first photo to decide',
        (tester) async {
      final folder = makeShoot(4, decisions: {1: 'keep', 2: 'skip'});
      final other = makeShoot(2);
      final review = await ReviewTester.pump(
        tester,
        prefs: {
          'lastCullDir': folder.path,
          'recentCullDirs': [folder.path, other.path],
        },
      );
      final resume = find.widgetWithText(
        FilledButton,
        'Resume ${p.basename(folder.path)}',
      );
      expect(resume, findsOneWidget);
      expect(find.text('Open another folder'), findsOneWidget);

      await tester.tap(resume);
      await review.opened(folder);
      expect(find.byType(Stage), findsOneWidget);
      expect(review.current, 3);
    });

    testWidgets('an earlier folder is one click away', (tester) async {
      final last = makeShoot(1);
      final earlier = makeShoot(2);
      final review = await ReviewTester.pump(
        tester,
        prefs: {
          'lastCullDir': last.path,
          'recentCullDirs': [last.path, earlier.path, '/no/longer/there'],
        },
      );
      expect(find.text('Recent folders'), findsOneWidget);
      expect(find.text('there'), findsNothing);
      await tester.tap(find.text(p.basename(earlier.path)));
      await review.opened(earlier);
      expect(find.byType(Stage), findsOneWidget);
      expect(review.prefs.recentCullDirs, [earlier.path, last.path]);
    });
  });

  testWidgets('says that a folder is being read', (tester) async {
    final review = await ReviewTester.pump(tester);
    review.controller.change((s) => s.copyWith(loading: true));
    await tester.pump();
    expect(find.text('Reading the folder'), findsOneWidget);
    expect(find.text('Open a folder'), findsNothing);

    // The photos of the open folder stay until those of the next are there.
    review.controller.change((s) => s.copyWith(loading: false));
    await review.open(makeShoot(3));
    review.controller.change((s) => s.copyWith(loading: true));
    await tester.pump();
    expect(find.byType(Stage), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('says what to expect of a folder without photos',
      (tester) async {
    final folder = makeShoot(0);
    final other = makeShoot(1);
    final review = await ReviewTester.pump(
      tester,
      folder: folder,
      prefs: {
        'recentCullDirs': [other.path],
      },
    );
    expect(
      find.text('No photos in ${p.basename(folder.path)}'),
      findsOneWidget,
    );
    expect(find.text('Open another folder'), findsOneWidget);
    expect(find.text(p.basename(other.path)), findsOneWidget);

    // Photos that were copied there meanwhile show up.
    File(p.join(folder.path, 'DSC0001.JPG')).writeAsBytesSync([0]);
    await tester.tap(find.text('Read the folder again'));
    await review.catchUp(() => review.state.pairs.isNotEmpty);
    expect(find.byType(Stage), findsOneWidget);
  });

  group('a folder that can’t be opened', () {
    const problem = 'This folder can’t be opened. It may have been moved, or '
        'its drive may be disconnected.';

    testWidgets('is explained at the start', (tester) async {
      final review = await ReviewTester.pump(tester);
      review.controller.change((s) => s.copyWith(error: problem));
      await tester.pump();
      expect(find.text(problem), findsOneWidget);
      expect(find.text('Open a folder'), findsOneWidget);
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump();
      expect(find.text(problem), findsNothing);
    });

    testWidgets('leaves the open one as it is', (tester) async {
      final review = await ReviewTester.pump(tester, folder: makeShoot(3));
      await review.press(LogicalKeyboardKey.arrowRight);
      review.controller.change((s) => s.copyWith(error: problem));
      await tester.pump();
      expect(find.text(problem), findsOneWidget);
      expect(find.byType(Stage), findsOneWidget);
      expect(review.current, 2);
    });

    testWidgets('is no longer talked about once another one is open',
        (tester) async {
      const warning = '“Birds” could not be found.';
      final review = await ReviewTester.pump(tester);
      review.filePick.warning = warning;
      await tester.tap(find.text('Open a folder'));
      await review.settle();
      expect(find.text(warning), findsOneWidget);

      // As the Sort screen does when it hands over its photos.
      await review.open(makeShoot(2));
      expect(find.text(warning), findsNothing);
    });

    testWidgets('is explained when the app may not read it', (tester) async {
      final review = await ReviewTester.pump(tester);
      review.filePick.warning = 'This folder can’t be read directly.';
      await tester.tap(find.text('Open a folder'));
      await review.settle();
      expect(find.text('This folder can’t be read directly.'), findsOneWidget);

      // Another try with another folder leaves nothing of it.
      final folder = makeShoot(1);
      review.filePick
        ..warning = null
        ..path = folder.path;
      await tester.tap(find.text('Open a folder'));
      await review.opened(folder);
      expect(find.byType(Stage), findsOneWidget);
      expect(find.text('This folder can’t be read directly.'), findsNothing);
    });
  });

  testWidgets('passes on what happened to earlier decisions', (tester) async {
    const notice = 'Some decisions could not be read.';
    final review = await ReviewTester.pump(tester, folder: makeShoot(2));
    review.controller.change((s) => s.copyWith(notice: notice));
    await tester.pump();
    expect(find.text(notice), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pump();
    expect(find.text(notice), findsNothing);
  });

  group('decisions that can’t be saved', () {
    final warning = find.textContaining('Your decisions can’t be saved');
    final question = find.text('Give up your latest decisions?');
    bool isAsked() => question.evaluate().isNotEmpty;

    /// Keeps a photo of a drive that was pulled out.
    Future<ReviewTester> decideWithoutSaving(WidgetTester tester) async {
      final folder = makeShoot(3);
      final review = await ReviewTester.pump(tester, folder: folder);
      expect(warning, findsNothing);
      final pulledOut = folder.renameSync('${folder.path}_away');
      addTearDown(() {
        if (pulledOut.existsSync()) pulledOut.deleteSync(recursive: true);
      });
      await review.press(LogicalKeyboardKey.keyK);
      await review.catchUp(() => review.state.saveFailed);
      return review;
    }

    void plugIn(Directory folder) =>
        Directory('${folder.path}_away').renameSync(folder.path);

    String savedIn(Directory folder) =>
        File(p.join(folder.path, 'cull_session.json')).readAsStringSync();

    testWidgets('are said to be in danger for as long as they are',
        (tester) async {
      final review = await decideWithoutSaving(tester);
      expect(warning, findsOneWidget);
      expect(find.byTooltip('Dismiss'), findsNothing);
      review.state.dir!.createSync();
      await review.press(LogicalKeyboardKey.keyK);
      await review.catchUp(() => !review.state.saveFailed);
      expect(warning, findsNothing);
    });

    testWidgets('can be saved when the drive is back', (tester) async {
      final review = await decideWithoutSaving(tester);
      await tester.tap(find.text('Try again'));
      await review.catchUp();
      expect(warning, findsOneWidget);

      plugIn(review.state.dir!);
      await tester.tap(find.text('Try again'));
      await review.catchUp(() => !review.state.saveFailed);
      expect(warning, findsNothing);
      expect(savedIn(review.state.dir!), '{"${nameOf(1)}":"keep"}');
    });

    testWidgets('are saved without a question if the drive is back',
        (tester) async {
      final review = await decideWithoutSaving(tester);
      final folder = review.state.dir!;
      final next = makeShoot(1);
      review.filePick.path = next.path;
      plugIn(folder);
      await chooseFromMenu(review, 'Open another folder');
      await review.opened(next);
      expect(find.byType(AlertDialog), findsNothing);
      expect(review.state.dir!.path, next.path);
      expect(savedIn(folder), '{"${nameOf(1)}":"keep"}');
    });

    testWidgets('are not given up without asking', (tester) async {
      final review = await decideWithoutSaving(tester);
      final folder = review.state.dir!.path;
      final next = makeShoot(1);
      review.filePick.path = next.path;

      for (final way in ['Open another folder', 'Read the folder again']) {
        await chooseFromMenu(review, way);
        await review.catchUp(isAsked);
        expect(question, findsOneWidget);
        await review.press(LogicalKeyboardKey.enter);
        await review.catchUp();
        expect(find.byType(AlertDialog), findsNothing);
        expect(review.state.dir!.path, folder, reason: way);
        expect(review.decisionOn(1), CullFlag.keep, reason: way);
        expect(review.state.error, isNull, reason: way);
      }

      await chooseFromMenu(review, 'Open another folder');
      await review.catchUp(isAsked);
      await tester.tap(find.text('Give them up'));
      await review.settle();
      await review.opened(next);
      expect(find.byType(Stage), findsOneWidget);
      expect(warning, findsNothing);
    });
  });

  group('the folder menu', () {
    testWidgets('names the folder and leads to others', (tester) async {
      final earlier = makeShoot(2);
      final folder = makeShoot(3);
      final review = await ReviewTester.pump(
        tester,
        folder: folder,
        prefs: {
          'recentCullDirs': [earlier.path],
        },
      );
      expect(find.text(p.basename(folder.path)), findsOneWidget);
      await openMenu(review);
      expect(
        find.text(p.basename(folder.path)),
        findsOneWidget,
        reason: 'the open folder is not offered again',
      );
      await tester.tap(find.text(p.basename(earlier.path)));
      await review.opened(earlier);
      await review.settle();
      expect(find.text(p.basename(earlier.path)), findsOneWidget);
    });

    testWidgets('reads the folder again and stays on the photo',
        (tester) async {
      final folder = makeShoot(3);
      final review = await ReviewTester.pump(tester, folder: folder);
      await review.press(LogicalKeyboardKey.arrowRight);
      File(p.join(folder.path, 'DSC0000.JPG')).writeAsBytesSync([0]);
      await chooseFromMenu(review, 'Read the folder again');
      await review.catchUp(() => review.state.pairs.length == 4);
      expect(review.state.currentPair!.stem, nameOf(2));
    });

    testWidgets('shows the folder outside of the app', (tester) async {
      final folder = makeShoot(1);
      final review = await ReviewTester.pump(tester, folder: folder);
      await chooseFromMenu(review, 'Show in file manager');
      expect(review.folderAccess.revealed, [folder.path]);
      expect(find.byType(SnackBar), findsNothing);

      review.folderAccess.fails = true;
      await chooseFromMenu(review, 'Show in file manager');
      expect(
        find.text(
          'The file manager could not be opened. The folder is at '
          '${folder.path}',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await review.settle();
    });
  });

  for (final layout in ReviewLayout.values) {
    testWidgets('a smaller folder takes the place of a larger one: $layout',
        (tester) async {
      final review = await ReviewTester.pump(tester, folder: makeShoot(60));
      review.controller
        ..setLayout(layout)
        ..last();
      await review.settle();
      await review.open(makeShoot(2, decisions: {1: 'keep'}));
      expect(tester.takeException(), isNull);
      expect(review.current, 2);
      expect(find.text(nameOf(2)), findsWidgets);
      expect(find.text(nameOf(60)), findsNothing);
      await review.open(makeShoot(0));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('No photos in'), findsOneWidget);
    });
  }

  testWidgets('takes a dropped folder only while it is in front',
      (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(2));
    bool takesDrops() => tester
        .widget<FolderDropTarget>(find.byType(FolderDropTarget))
        .enabled;
    expect(takesDrops(), isTrue);

    await openMenu(review);
    expect(takesDrops(), isFalse, reason: 'a menu is open');
    await review.press(LogicalKeyboardKey.escape);
    expect(takesDrops(), isTrue);
    await review.show(active: false);
    expect(takesDrops(), isFalse, reason: 'the other tab is shown');
    await review.show();

    final dropped = makeShoot(1);
    tester
        .widget<FolderDropTarget>(find.byType(FolderDropTarget))
        .onFolder(dropped.path);
    await review.opened(dropped);
    expect(find.text(p.basename(dropped.path)), findsOneWidget);
  });
}
