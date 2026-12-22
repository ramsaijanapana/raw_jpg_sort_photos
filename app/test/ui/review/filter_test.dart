import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/contact_sheet.dart';
import 'package:photo_sorter/ui/review/filmstrip.dart';
import 'package:photo_sorter/ui/review/stage.dart';
import 'package:photo_sorter/ui/review/thumbnail.dart';

import 'harness.dart';

/// Names of the photos in the filmstrip or on the sheet.
List<String> thumbnails(WidgetTester tester, Type parent) => [
      for (final thumbnail in tester.widgetList<Thumbnail>(
        find.descendant(
          of: find.byType(parent),
          matching: find.byType(Thumbnail),
        ),
      ))
        thumbnail.photo.id,
    ];

void main() {
  setUpAll(loadAppFonts);

  testWidgets('says how many photos each filter shows', (tester) async {
    final semantics = tester.ensureSemantics();
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(
        1200,
        decisions: {1: 'keep', 2: 'keep', 3: 'skip'},
      ),
    );
    void expectCounts(String undecided, String kept, String skipped) {
      for (final label in [
        'All, 1,200 photos',
        'To decide, $undecided photos',
        'Kept, $kept photos',
        'Skipped, $skipped',
      ]) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
    }

    expectCounts('1,197', '2', '1 photo');
    await review.press(LogicalKeyboardKey.keyX);
    expectCounts('1,196', '2', '2 photos');
    semantics.dispose();
  });

  testWidgets('shows only the photos that pass, from the nearest one on',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(9, decisions: {1: 'keep', 2: 'skip', 6: 'keep'}),
    );
    expect(review.current, 3, reason: 'the first one to decide');

    await tester.tap(find.text('Kept'));
    await review.settle();
    expect(review.current, 6);
    expect(thumbnails(tester, Filmstrip), [nameOf(1), nameOf(6)]);
    await review.press(LogicalKeyboardKey.arrowLeft);
    expect(review.current, 1);

    await review.press(LogicalKeyboardKey.keyG);
    expect(thumbnails(tester, ContactSheet), [nameOf(1), nameOf(6)]);

    await tester.tap(find.text('All'));
    await review.settle();
    expect(review.current, 1);
    expect(thumbnails(tester, ContactSheet), hasLength(9));
  });

  testWidgets('a decision takes a photo out of the filter, but not at once',
      (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(3));
    await tester.tap(find.text('To decide'));
    await review.settle();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.pump(const Duration(milliseconds: 60));
    expect(review.current, 1);
    expect(
      find.descendant(of: find.byType(Stage), matching: find.text('Kept')),
      findsOneWidget,
    );
    await review.settle();
    expect(review.current, 2);
    expect(thumbnails(tester, Filmstrip), [nameOf(2), nameOf(3)]);
  });

  testWidgets('the last decision is seen before the work is done',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(3, decisions: {1: 'keep', 2: 'skip'}),
    );
    await tester.tap(find.text('To decide'));
    await review.settle();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(Stage), findsOneWidget);
    expect(find.text('Every photo is decided'), findsNothing);

    await review.settle();
    expect(find.byType(Stage), findsNothing);
    expect(find.text('Every photo is decided'), findsOneWidget);
    expect(find.text('2 kept, 1 skipped.'), findsOneWidget);

    // There is no photo that these could be about.
    await review.press(LogicalKeyboardKey.keyX);
    await review.press(LogicalKeyboardKey.keyU);
    expect(review.state.keptCount, 2);

    await review.press(LogicalKeyboardKey.keyZ);
    expect(find.byType(Stage), findsOneWidget);
    expect(review.current, 3);
    expect(review.decisionOn(3), CullFlag.undecided);
  });

  testWidgets('from there the kept photos can be looked through',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(5, decisions: {
        1: 'skip',
        2: 'keep',
        3: 'skip',
        4: 'keep',
        5: 'skip',
      }),
    );
    await tester.tap(find.text('To decide'));
    await review.settle();
    expect(find.text('Every photo is decided'), findsOneWidget);
    await tester.tap(find.text('Look through the kept ones'));
    await review.settle();
    expect(review.state.filter, CullFilter.keep);
    expect(review.current, 2);
  });

  testWidgets('a filter with nothing in it leads back to all photos',
      (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(3));
    for (final (filter, title) in [
      ('Kept', 'No kept photos yet'),
      ('Skipped', 'No skipped photos'),
    ]) {
      await tester.tap(find.text(filter));
      await review.settle();
      expect(find.text(title), findsOneWidget);
      expect(find.byType(Stage), findsNothing);
      await tester.tap(find.text('Show all photos'));
      await review.settle();
      expect(review.state.filter, CullFilter.all);
      expect(find.byType(Stage), findsOneWidget);
    }
  });

  testWidgets('changing one’s mind while looking through the kept photos',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(5, decisions: {2: 'keep', 4: 'keep'}),
    );
    await tester.tap(find.text('Kept'));
    await review.settle();
    expect(review.current, 2);
    await review.press(LogicalKeyboardKey.keyX);
    expect(review.current, 4);
    expect(thumbnails(tester, Filmstrip), [nameOf(4)]);

    // Taking the last one out as well leaves it up to be put back.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(Stage), findsOneWidget);
    await review.settle();
    expect(find.text('No kept photos yet'), findsOneWidget);
    await review.press(LogicalKeyboardKey.keyZ);
    expect(review.current, 4);
    expect(review.decisionOn(4), CullFlag.keep);
    expect(find.byType(Stage), findsOneWidget);
  });

  group('once everything is decided', () {
    testWidgets('says what comes next, until it is dismissed', (tester) async {
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(3, decisions: {1: 'skip', 2: 'keep'}),
      );
      final news = find.text('All 3 photos are decided.');
      expect(news, findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Export 1 kept'),
          findsOneWidget);

      await review.press(LogicalKeyboardKey.keyK);
      expect(news, findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Export 2 kept'),
        findsOneWidget,
        reason: 'now the main action',
      );

      await tester.tap(find.byTooltip('Dismiss'));
      await review.settle();
      expect(news, findsNothing);
      await review.press(LogicalKeyboardKey.keyX);
      expect(news, findsNothing, reason: 'nothing was left to decide');

      // It is news again after there was something left to decide.
      await review.press(LogicalKeyboardKey.keyU);
      await review.press(LogicalKeyboardKey.keyK);
      expect(news, findsOneWidget);

      await tester.tap(find.text('Look through the kept ones'));
      await review.settle();
      expect(review.state.filter, CullFilter.keep);
      expect(review.current, 2);
      expect(news, findsNothing);
    });

    testWidgets('says so again for the next folder', (tester) async {
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(1, decisions: {1: 'keep'}),
      );
      final news = find.text('The only photo is decided.');
      expect(news, findsOneWidget);
      await tester.tap(find.byTooltip('Dismiss'));
      await review.settle();
      expect(news, findsNothing);
      await review.open(makeShoot(1, decisions: {1: 'keep'}));
      expect(news, findsOneWidget);
    });

    testWidgets('does not lead to kept photos when there are none',
        (tester) async {
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(2, decisions: {1: 'skip', 2: 'skip'}),
      );
      expect(find.text('All 2 photos are decided.'), findsOneWidget);
      expect(find.text('Look through the kept ones'), findsNothing);
      expect(find.text('Export kept'), findsOneWidget);
      await tester.tap(find.text('Export kept'));
      await review.settle();
      expect(find.byType(AlertDialog), findsNothing);

      await tester.tap(find.text('To decide'));
      await review.settle();
      expect(find.text('You skipped all of them.'), findsOneWidget);
      expect(find.text('Show all photos'), findsOneWidget);
    });
  });
}
