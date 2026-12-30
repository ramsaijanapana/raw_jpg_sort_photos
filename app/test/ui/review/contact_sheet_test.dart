import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/contact_sheet.dart';
import 'package:photo_sorter/ui/review/thumbnail.dart';

import 'harness.dart';

const _sheet = {'contactSheet': true};

/// The name of photo [number] on the sheet. The current photo is named below
/// the sheet as well.
Finder _name(int number) => find.descendant(
      of: find.byType(ContactSheet),
      matching: find.text(nameOf(number)),
    );

/// The photo with a [number] on the sheet.
Finder _photo(int number) => find.ancestor(
      of: _name(number),
      matching: find.byType(MouseRegion),
    ).first;

ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byType(ContactSheet),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a click selects and a double-click opens', (tester) async {
    final review =
        await ReviewTester.pump(tester, folder: makeShoot(9), prefs: _sheet);

    await tester.tap(_photo(4), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 500));
    expect(review.current, 4);
    await tester.tap(_photo(4), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 500));
    expect(review.state.layout, ReviewLayout.sheet);

    await tester.tap(_photo(6), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 100));
    expect(review.current, 6, reason: 'does not wait for a second click');
    await tester.tap(_photo(6), kind: PointerDeviceKind.mouse);
    await review.settle();
    expect(review.current, 6);
    expect(review.state.layout, ReviewLayout.single);
  });

  testWidgets('a finger opens the photo it has selected', (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(9),
      size: const Size(390, 844),
      prefs: _sheet,
    );
    await tester.tap(_photo(5));
    await tester.pump(const Duration(seconds: 2));
    expect(review.current, 5);
    expect(review.state.layout, ReviewLayout.sheet);
    await tester.tap(_photo(5));
    await review.settle();
    expect(review.state.layout, ReviewLayout.single);
  });

  testWidgets('keeps and skips the photo under the pointer without going to it',
      (tester) async {
    final review =
        await ReviewTester.pump(tester, folder: makeShoot(9), prefs: _sheet);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    expect(find.byTooltip('Keep'), findsNothing);

    await mouse.moveTo(tester.getCenter(_photo(3)));
    await tester.pump();
    await tester.tap(find.byTooltip('Keep'), kind: PointerDeviceKind.mouse);
    await review.settle();
    expect(review.decisionOn(3), CullFlag.keep);
    await tester.tap(find.byTooltip('Skip'), kind: PointerDeviceKind.mouse);
    await review.settle();
    expect(review.decisionOn(3), CullFlag.skip);
    await tester.tap(
      find.byTooltip('Clear the decision'),
      kind: PointerDeviceKind.mouse,
    );
    await review.settle();
    expect(review.decisionOn(3), CullFlag.undecided);

    expect(review.current, 1);
    expect(review.decisionOn(1), CullFlag.undecided);
    expect(review.state.layout, ReviewLayout.sheet);

    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(find.byTooltip('Keep'), findsNothing);
  });

  testWidgets('a decided photo leaves the sheet and the next one is selected',
      (tester) async {
    final review =
        await ReviewTester.pump(tester, folder: makeShoot(9), prefs: _sheet);
    await tester.tap(find.text('To decide'));
    await review.settle();
    await review.press(LogicalKeyboardKey.arrowRight);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await review.settle();
    expect(find.byType(Thumbnail), findsNWidgets(8));
    expect(review.current, 3);

    // With the pointer nothing else moves.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(_photo(6)));
    await tester.pump();
    await tester.tap(find.byTooltip('Skip'), kind: PointerDeviceKind.mouse);
    await review.settle();
    expect(find.byType(Thumbnail), findsNWidgets(7));
    expect(review.current, 3);
    expect(review.decisionOn(6), CullFlag.skip);
  });

  testWidgets('stays where it was scrolled to while the pointer decides',
      (tester) async {
    final review =
        await ReviewTester.pump(tester, folder: makeShoot(300), prefs: _sheet);
    await tester.tap(find.text('To decide'));
    await review.settle();
    _scroll(tester).jumpTo(4000);
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(
      location: tester.getCenter(find.byType(ContactSheet)),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Skip'), kind: PointerDeviceKind.mouse);
    await review.settle();
    expect(review.state.skipCount, 1);
    expect(_scroll(tester).pixels, 4000);
    expect(review.current, 1);

    // A message above the photos takes away some height, and gives it back.
    review.controller.change((s) => s.copyWith(notice: 'Something happened.'));
    await review.settle();
    expect(_scroll(tester).pixels, 4000);
    await tester.tap(find.byTooltip('Dismiss'));
    await review.settle();
    expect(_scroll(tester).pixels, 4000);

    // Any key leads back to the selection.
    await review.press(LogicalKeyboardKey.arrowRight);
    expect(_scroll(tester).pixels, 0);
  });

  testWidgets('another width keeps the photos in sight', (tester) async {
    final review =
        await ReviewTester.pump(tester, folder: makeShoot(300), prefs: _sheet);
    bool inSight(int number) {
      if (_name(number).evaluate().isEmpty) return false;
      final sheet = tester.getRect(find.byType(ContactSheet));
      final photo = tester.getRect(_photo(number));
      return photo.top >= sheet.top && photo.bottom <= sheet.bottom;
    }

    _scroll(tester).jumpTo(4000);
    await tester.pump();
    final [seen, ...] = [
      for (var number = 1; number <= 300; number++)
        if (inSight(number)) number,
    ];
    const sizes = [Size(760, 700), Size(390, 844), Size(1500, 900)];
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await review.settle();
      expect(inSight(seen), isTrue, reason: '$size');
    }

    // The selection comes first while it is in sight.
    await review.press(LogicalKeyboardKey.end);
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await review.settle();
      // The sheet starts to scroll once it has its new size.
      await review.settle();
      expect(inSight(300), isTrue, reason: '$size');
    }
  });

  testWidgets('never leaves the selection on a photo that is gone',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(5, decisions: {2: 'keep', 4: 'keep'}),
      prefs: _sheet,
    );
    await tester.tap(find.text('Kept').first);
    await review.settle();
    await review.press(LogicalKeyboardKey.end);
    expect(review.current, 4);

    // The last one: there is no next, so the selection has to go back.
    await review.press(LogicalKeyboardKey.keyU);
    expect(find.byType(Thumbnail), findsOneWidget);
    expect(review.current, 2);
    await review.press(LogicalKeyboardKey.keyX);
    expect(review.decisionOn(4), CullFlag.undecided);
    expect(review.decisionOn(2), CullFlag.skip);
    expect(find.text('No kept photos yet'), findsOneWidget);
  });

  testWidgets('3,000 photos: builds what is in view and follows the selection',
      (tester) async {
    final review =
        await ReviewTester.pump(tester, folder: makeShoot(3000), prefs: _sheet);
    expect(find.byType(Thumbnail).evaluate().length, lessThan(60));

    await review.press(LogicalKeyboardKey.end);
    expect(review.current, 3000);
    expect(find.byType(Thumbnail).evaluate().length, lessThan(60));
    final sheet = tester.getRect(find.byType(GridView));
    expect(
      sheet.contains(tester.getRect(find.text(nameOf(3000)).first).bottomLeft),
      isTrue,
    );

    // Opening and closing a photo comes back to the same place.
    await review.press(LogicalKeyboardKey.enter);
    review.controller.goto(1499);
    await review.press(LogicalKeyboardKey.keyG);
    expect(
      sheet.contains(tester.getRect(find.text(nameOf(1500)).first).center),
      isTrue,
    );
    for (var i = 0; i < 12; i++) {
      await review.press(LogicalKeyboardKey.arrowDown);
    }
    expect(
      sheet.contains(
        tester.getRect(find.text(nameOf(review.current)).first).center,
      ),
      isTrue,
    );
  });

  testWidgets('photos are never cropped', (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(2));
    await review.giveThumbnail(1, width: 256, height: 171);
    await review.giveThumbnail(2, width: 171, height: 256);
    await review.press(LogicalKeyboardKey.keyG);

    final [wide, upright] = [
      for (final photo in tester.renderObjectList<RenderBox>(
        find.descendant(
          of: find.byType(Thumbnail),
          matching: find.byType(RawImage),
        ),
      ))
        photo.size,
    ];
    expect(wide.aspectRatio, closeTo(256 / 171, 0.02));
    expect(upright.aspectRatio, closeTo(171 / 256, 0.02));
  });
}
