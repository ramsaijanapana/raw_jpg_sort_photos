import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/review_shortcuts.dart';
import 'package:photo_sorter/ui/review/stage.dart';
import 'package:photo_sorter/ui/review/thumbnail.dart';

import 'harness.dart';

double zoomOf(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer))
    .transformationController!
    .value
    .getMaxScaleOnAxis();

void main() {
  testWidgets('one photo: moves and decides', (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(9));

    await review.press(LogicalKeyboardKey.arrowRight);
    expect(review.current, 2);
    await review.press(LogicalKeyboardKey.arrowLeft);
    expect(review.current, 1);

    await review.press(LogicalKeyboardKey.keyK);
    await review.press(LogicalKeyboardKey.arrowUp);
    await review.press(LogicalKeyboardKey.keyX);
    await review.press(LogicalKeyboardKey.arrowDown);
    expect(
      [for (var i = 1; i <= 4; i++) review.decisionOn(i)],
      [CullFlag.keep, CullFlag.keep, CullFlag.skip, CullFlag.skip],
    );
    expect(review.current, 5, reason: 'a decision leads to the next photo');

    await review.press(LogicalKeyboardKey.keyP);
    expect(review.decisionOn(5), CullFlag.keep);

    await review.press(LogicalKeyboardKey.home);
    expect(review.current, 1);
    await review.press(LogicalKeyboardKey.keyU);
    expect(review.decisionOn(1), CullFlag.undecided);
    expect(review.current, 1);
    await review.press(LogicalKeyboardKey.end);
    expect(review.current, 9);
  });

  testWidgets('undo works with and without Ctrl or Cmd', (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(5));
    for (var i = 0; i < 3; i++) {
      await review.press(LogicalKeyboardKey.keyK);
    }
    await review.press(LogicalKeyboardKey.keyZ);
    expect(review.state.keptCount, 2);
    await review.pressWith(
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.keyZ,
    );
    expect(review.state.keptCount, 1);
    await review.pressWith(
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.keyZ,
    );
    expect(review.state.keptCount, 0);
    expect(review.current, 1);
  });

  testWidgets('holding a key moves on, but decides only once', (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(20));

    await review.hold(LogicalKeyboardKey.arrowRight, times: 5);
    expect(review.current, 7);

    for (final key in [
      LogicalKeyboardKey.keyK,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.keyX,
      LogicalKeyboardKey.arrowDown,
    ]) {
      final before = review.state.decidedCount;
      await review.hold(key);
      expect(review.state.decidedCount, before + 1, reason: key.keyLabel);
    }

    await review.hold(LogicalKeyboardKey.keyZ);
    expect(review.state.decidedCount, 3);
    await review.hold(LogicalKeyboardKey.keyG);
    expect(review.state.layout, ReviewLayout.sheet);
  });

  testWidgets('switches what is shown', (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(3));

    await review.press(LogicalKeyboardKey.space);
    expect(zoomOf(tester), greaterThan(1.5));
    await review.press(LogicalKeyboardKey.space);
    expect(zoomOf(tester), 1);

    await review.press(LogicalKeyboardKey.keyL);
    expect(find.text('Zoom held'), findsOneWidget);
    await review.press(LogicalKeyboardKey.keyL);
    expect(find.text('Zoom held'), findsNothing);

    await review.press(LogicalKeyboardKey.keyR);
    expect(review.state.source, PhotoSource.raw);

    await review.press(LogicalKeyboardKey.keyI);
    expect(review.prefs.showExif, isFalse);
    await review.press(LogicalKeyboardKey.keyI);
    expect(review.prefs.showExif, isTrue);

    await review.press(LogicalKeyboardKey.keyG);
    expect(review.state.layout, ReviewLayout.sheet);
    await review.press(LogicalKeyboardKey.keyG);
    expect(review.state.layout, ReviewLayout.single);
  });

  testWidgets('contact sheet: moves in two dimensions and opens',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(13),
      size: const Size(1080, 760),
      prefs: {'contactSheet': true},
    );
    // Five photos to a row, and three in the last one.
    await review.press(LogicalKeyboardKey.arrowDown);
    expect(review.current, 6);
    await review.press(LogicalKeyboardKey.arrowRight);
    expect(review.current, 7);
    await review.press(LogicalKeyboardKey.arrowUp);
    expect(review.current, 2);
    await review.press(LogicalKeyboardKey.arrowUp);
    expect(review.current, 2, reason: 'there is no row above');
    await review.hold(LogicalKeyboardKey.arrowRight, times: 2);
    expect(review.current, 5);
    await review.press(LogicalKeyboardKey.arrowDown);
    await review.press(LogicalKeyboardKey.arrowDown);
    expect(review.current, 13, reason: 'the last row is shorter');
    await review.press(LogicalKeyboardKey.arrowDown);
    expect(review.current, 13);

    expect(review.state.decidedCount, 0, reason: 'arrows only move here');
    await review.press(LogicalKeyboardKey.home);
    await review.press(LogicalKeyboardKey.keyK);
    await review.press(LogicalKeyboardKey.keyX);
    expect(review.decisionOn(1), CullFlag.keep);
    expect(review.decisionOn(2), CullFlag.skip);
    await review.press(LogicalKeyboardKey.keyZ);
    expect(review.decisionOn(2), CullFlag.undecided);

    for (final open in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await review.press(open);
      expect(review.state.layout, ReviewLayout.single);
      expect(review.current, 2);
      expect(zoomOf(tester), 1);
      await review.press(LogicalKeyboardKey.escape);
      expect(review.state.layout, ReviewLayout.sheet);
    }
  });

  testWidgets('works whatever was clicked last', (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(9));
    for (final target in [
      find.text('To decide'),
      find.text('RAW'),
      find.byTooltip('One photo (G)'),
      find.text('Undo'),
      find.byType(Thumbnail).last,
      find.byType(Stage),
    ]) {
      await tester.tap(target);
      await review.settle();
      final before = review.state.keptCount;
      await review.press(LogicalKeyboardKey.keyK);
      expect(review.state.keptCount, before + 1, reason: '$target');
    }
  });

  testWidgets('a button with the focus reacts to Enter, but not to Space',
      (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(9));
    Future<void> focus(String label) async {
      Focus.of(tester.element(find.text(label))).requestFocus();
      await tester.pump();
    }

    await focus('Skip');
    await review.press(LogicalKeyboardKey.enter);
    expect(review.decisionOn(1), CullFlag.skip);

    await review.press(LogicalKeyboardKey.space);
    expect(review.state.decidedCount, 1);
    expect(zoomOf(tester), greaterThan(1));

    // On the sheet Enter opens the photo, unless a button has the focus.
    await review.press(LogicalKeyboardKey.keyG);
    await focus('Keep');
    await review.press(LogicalKeyboardKey.enter);
    expect(review.decisionOn(2), CullFlag.keep);
    expect(review.state.layout, ReviewLayout.sheet);

    await review.press(LogicalKeyboardKey.space);
    expect(review.state.decidedCount, 2);
    expect(review.state.layout, ReviewLayout.single);
  });

  testWidgets('rests while a dialog or menu is open, or the screen is hidden',
      (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(9));
    Future<void> expectNoEffect(String reason) async {
      await review.press(LogicalKeyboardKey.keyK);
      await review.press(LogicalKeyboardKey.arrowRight);
      expect(review.state.decidedCount, 0, reason: reason);
      expect(review.current, 1, reason: reason);
    }

    await review.pressWith(
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.slash,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    await expectNoEffect('a dialog is open');
    await review.press(LogicalKeyboardKey.escape);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.byIcon(Icons.arrow_drop_down));
    await review.settle();
    expect(find.text('Open another folder'), findsOneWidget);
    await expectNoEffect('a menu is open');
    await review.press(LogicalKeyboardKey.escape);

    await review.show(active: false);
    await expectNoEffect('the screen is hidden');

    await review.show();
    await review.press(LogicalKeyboardKey.keyK);
    expect(review.state.decidedCount, 1);
  });

  testWidgets('the help lists the keys of the current layout', (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(3),
      size: const Size(1100, 900),
    );
    Future<void> expectListed(ReviewLayout layout) async {
      await tester.tap(find.byTooltip('Keyboard shortcuts (?)'));
      await review.settle();
      final dialog = find.byType(AlertDialog);
      for (final shortcut in reviewShortcuts(layout).values.expand((s) => s)) {
        expect(
          find.descendant(of: dialog, matching: find.text(shortcut.label)),
          findsWidgets,
          reason: shortcut.label,
        );
      }
      final onlySingle =
          find.descendant(of: dialog, matching: find.text('R'));
      final onlySheet =
          find.descendant(of: dialog, matching: find.text('Row above'));
      final single = layout == ReviewLayout.single;
      expect(onlySingle, single ? findsOneWidget : findsNothing);
      expect(onlySheet, single ? findsNothing : findsOneWidget);
      await tester.tap(find.text('Close'));
      await review.settle();
    }

    await expectListed(ReviewLayout.single);
    await review.press(LogicalKeyboardKey.keyG);
    await expectListed(ReviewLayout.sheet);
  });
}
