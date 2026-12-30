import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/stage.dart';

import 'harness.dart';

/// What a screen reader says about the photos, unasked.
void main() {
  setUpAll(loadAppFonts);

  /// What was said since the last question.
  List<String> said(WidgetTester tester) => [
        for (final announcement in tester.takeAnnouncements())
          announcement.message,
      ];

  /// What Android would read out, because it has only just come to stand there.
  List<String> liveText(WidgetTester tester) => [
        for (final node in find.semantics
            .byPredicate((node) => node.flagsCollection.isLiveRegion)
            .evaluate())
          node.label,
      ];

  /// Opens [folder], and waits until that has been said. It is read in real
  /// time, which the announcement then waits for as well.
  Future<ReviewTester> open(WidgetTester tester, Directory folder) async {
    final review = await ReviewTester.pump(tester, folder: folder);
    await tester.runAsync(() => Future<void>.delayed(advanceDelay * 3));
    await tester.pump();
    return review;
  }

  Future<void> press(ReviewTester review, LogicalKeyboardKey key) async {
    await review.press(key);
    await review.settle();
  }

  testWidgets('what was decided, and which photo is shown now',
      (tester) async {
    final review = await open(tester, makeShoot(4, decisions: {3: 'skip'}));
    expect(said(tester), ['DSC0001, 1 of 4']);

    for (final (key, words) in [
      (LogicalKeyboardKey.keyK, 'Kept. DSC0002, 2 of 4'),
      (LogicalKeyboardKey.keyX, 'Skipped. DSC0004, 4 of 4'),
      // Nothing is left to go on to.
      (LogicalKeyboardKey.keyK, 'Kept.'),
      (LogicalKeyboardKey.keyU, 'Decision cleared.'),
      (LogicalKeyboardKey.arrowLeft, 'DSC0003, 3 of 4, already skipped'),
      (LogicalKeyboardKey.keyZ, 'Undone. DSC0004, 4 of 4, already kept'),
      (LogicalKeyboardKey.keyZ, 'Decision cleared.'),
      (LogicalKeyboardKey.keyZ, 'Undone. DSC0002, 2 of 4'),
    ]) {
      await press(review, key);
      expect(said(tester), [words]);
    }

    // Nothing has happened.
    await press(review, LogicalKeyboardKey.keyR);
    await press(review, LogicalKeyboardKey.home);
    said(tester);
    await press(review, LogicalKeyboardKey.arrowLeft);
    expect(said(tester), isEmpty);
  });

  testWidgets('a decision from before is none that was just made',
      (tester) async {
    final review = await open(tester, makeShoot(1));
    expect(said(tester), ['DSC0001, 1 of 1']);
    await tester.runAsync(() async {
      final next = makeShoot(1, decisions: {1: 'keep'});
      await review.controller.openFolder(next.path);
      await Future<void>.delayed(advanceDelay * 3);
    });
    expect(said(tester), ['DSC0001, 1 of 1, already kept']);
  });

  testWidgets('only the last of several things in a row', (tester) async {
    final review = await open(tester, makeShoot(1200));
    said(tester);
    await review.hold(LogicalKeyboardKey.arrowRight, times: 20);
    await review.settle();
    expect(said(tester), ['DSC0022, 22 of 1,200']);

    for (final key in [LogicalKeyboardKey.keyK, LogicalKeyboardKey.keyX]) {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 150));
    }
    await review.settle();
    expect(review.current, 24);
    expect(said(tester), ['Skipped. DSC0024, 24 of 1,200']);
  });

  testWidgets('nothing while the other screen is in front', (tester) async {
    final review = await open(tester, makeShoot(3));
    said(tester);
    await review.show(active: false);
    review.controller.goto(1);
    await review.settle();
    await review.show();
    await review.settle();
    expect(said(tester), isEmpty);
  });

  testWidgets('on Android too, which takes no announcements', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(supportsAnnounce: false);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final review = await open(tester, makeShoot(3));
    expect(liveText(tester), ['DSC0001, 1 of 3']);
    final place = tester.getRect(find.byType(Stage));
    await press(review, LogicalKeyboardKey.keyK);
    expect(liveText(tester), ['Kept. DSC0002, 2 of 3']);
    expect(said(tester), isEmpty);
    expect(tester.getRect(find.byType(Stage)), place);
    expect(find.textContaining('Kept.'), findsNothing);

    // It would be read out again if it were still there afterwards.
    await review.show(active: false);
    await review.show();
    expect(liveText(tester), isEmpty);
    expect(review.decisionOn(1), CullFlag.keep);
    expect(review.state.filter, CullFilter.all);
  });
}
