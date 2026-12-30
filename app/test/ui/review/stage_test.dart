import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/exif_reader.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/ui/review/stage.dart';
import 'package:photo_sorter/ui/review/stage_images.dart';
import 'package:photo_sorter/ui/review/stage_zoom.dart';
import 'package:photo_sorter/ui/widgets/key_cap.dart';

import 'harness.dart';

/// Decoded pictures on the stage, sharp ones and thumbnails alike.
Finder get _pictures => find.descendant(
      of: find.byType(InteractiveViewer),
      matching: find.byType(RawImage),
    );

/// Width in pixels of the picture on the stage, or 0 while there is none.
int _decodedWidth(WidgetTester tester) =>
    tester.widget<RawImage>(_pictures).image?.width ?? 0;

StageZoom _zoom(WidgetTester tester) =>
    tester.widget<Stage>(find.byType(Stage)).zoom;

/// Waits until the photos with these [numbers] are decoded at the size of the
/// stage, or also in full.
Future<void> _ready(
  ReviewTester review,
  List<int> numbers, {
  bool full = false,
}) {
  final stage = find.byType(Stage);
  final images = review.tester.widget<Stage>(stage).images;
  bool isReady(int number) {
    final photo = review.state.pairs[number - 1];
    final StagePhoto(:size, :fitted, full: inFull) =
        images.photo(previewPathFor(photo, review.state.source)).value;
    return size != null &&
        fitted?.width ==
            fitWithin(size, review.tester.getSize(stage)).width &&
        (!full || inFull != null);
  }

  return review.catchUp(() => numbers.every(isReady));
}

void main() {
  setUpAll(loadAppFonts);

  /// Previews of 3000 by 2000 pixels for every photo.
  late PreviewData preview;
  setUp(() async => preview = await makePreview(3000, 2000));

  testWidgets('a photo takes the exact place of its thumbnail', (tester) async {
    final read = Completer<PreviewData?>();
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(2),
      previews: (path) =>
          path.contains(nameOf(2)) ? read.future : Completer<Never>().future,
    );
    await review.giveThumbnail(2);
    await review.press(LogicalKeyboardKey.arrowRight);
    expect(_decodedWidth(tester), 256);

    // Once the file is read its shape is known, and decoding takes a while.
    read.complete(preview);
    await tester.pump();
    await tester.pump();
    expect(_decodedWidth(tester), 256);
    final soft = tester.getRect(_pictures);

    await review.catchUp(() => _decodedWidth(tester) != 256);
    final stage = tester.getSize(find.byType(Stage));
    expect(
      _decodedWidth(tester),
      fitWithin(const Size(3000, 2000), stage).width,
      reason: 'decoded to exactly the pixels it covers',
    );
    expect(tester.getRect(_pictures), soft);
  });

  testWidgets('says so when a photo takes long to become sharp',
      (tester) async {
    final read = Completer<PreviewData?>();
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(1),
      previews: (_) => read.future,
    );
    final note = find.text('Loading the sharp version');
    await tester.pump(const Duration(milliseconds: 200));
    expect(note, findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(note, findsOneWidget);
    read.complete(preview);
    await _ready(review, [1]);
    expect(note, findsNothing);
  });

  testWidgets('another card never shows the photos of the one before',
      (tester) async {
    final folder = makeShoot(1);
    final other = await tester.runAsync(() => makePreview(400, 600));
    var card = preview;
    final review = await ReviewTester.pump(
      tester,
      folder: folder,
      previews: (_) => card,
    );
    await _ready(review, [1]);
    expect(_zoom(tester).photoRect.size.aspectRatio, closeTo(3 / 2, 0.01));

    // In the same drive, with the same names.
    card = other!;
    await review.open(folder);
    await _ready(review, [1]);
    expect(_zoom(tester).photoRect.size.aspectRatio, closeTo(2 / 3, 0.01));
  });

  testWidgets('another card never shows the exposure of the one before',
      (tester) async {
    final folder = makeShoot(1);
    FutureOr<ExifSummary?> card = exposure;
    final review = await ReviewTester.pump(
      tester,
      folder: folder,
      details: (_) => card,
    );
    expect(find.text('ISO 100'), findsOneWidget);

    // In the same drive, with the same names, but slower to answer.
    final read = Completer<ExifSummary?>();
    card = read.future;
    await review.open(folder);
    expect(find.text('ISO 100'), findsNothing);
    read.complete(const ExifSummary(iso: 'ISO 6400'));
    await review.settle();
    expect(find.text('ISO 6400'), findsOneWidget);
  });

  testWidgets('another folder comes first, and nothing of the last one is read',
      (tester) async {
    final reads = <String>[];
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(5),
      previews: (path) {
        reads.add(path);
        return preview;
      },
    );
    await _ready(review, [1, 2, 3]);
    reads.clear();
    final next = makeShoot(5);
    await review.open(next);
    await _ready(review, [1, 2, 3]);
    expect(reads, [
      for (final number in [1, 2, 3])
        p.join(next.path, '${nameOf(number)}.JPG'),
    ]);
  });

  group('photos likely to come next are sharp at once', () {
    late ReviewTester review;
    late Set<String> reads;

    Future<void> open(WidgetTester tester, {int count = 9}) async {
      reads = {};
      review = await ReviewTester.pump(
        tester,
        folder: makeShoot(count),
        previews: (path) {
          reads.add(p.basename(path));
          return preview;
        },
      );
      await _ready(review, [1, 2, 3]);
    }

    /// Whether the picture on the stage is sharp in the first frame after
    /// [key] was pressed.
    Future<bool> sharpAfter(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      return _pictures.evaluate().isNotEmpty &&
          _decodedWidth(tester) ==
              fitWithin(
                const Size(3000, 2000),
                tester.getSize(find.byType(Stage)),
              ).width;
    }

    testWidgets('after opening a folder', (tester) async {
      await open(tester);
      expect(reads, {
        for (final number in [1, 2, 3]) '${nameOf(number)}.JPG',
      });
      for (final number in [2, 3]) {
        expect(
          await sharpAfter(tester, LogicalKeyboardKey.arrowRight),
          isTrue,
          reason: nameOf(number),
        );
        expect(review.current, number);
      }
    });

    testWidgets('going back and forth', (tester) async {
      await open(tester);
      await review.press(LogicalKeyboardKey.arrowRight);
      await review.press(LogicalKeyboardKey.arrowRight);
      await _ready(review, [2, 3, 4, 5]);
      expect(await sharpAfter(tester, LogicalKeyboardKey.arrowLeft), isTrue);
      expect(await sharpAfter(tester, LogicalKeyboardKey.arrowRight), isTrue);
    });

    testWidgets('after switching to the RAW files', (tester) async {
      await open(tester);
      reads.clear();
      await review.press(LogicalKeyboardKey.keyR);
      await _ready(review, [1, 2, 3]);
      expect(reads, {
        for (final number in [1, 2, 3]) '${nameOf(number)}.ARW',
      });
      expect(await sharpAfter(tester, LogicalKeyboardKey.arrowRight), isTrue);
    });

    testWidgets('after another filter', (tester) async {
      await open(tester);
      for (final number in [6, 8]) {
        await tester.runAsync(
          () => review.controller.setFlagAt(number - 1, CullFlag.keep),
        );
      }
      await tester.tap(find.text('Kept').first);
      await review.settle();
      await _ready(review, [6, 8]);
      expect(review.current, 6);
      expect(await sharpAfter(tester, LogicalKeyboardKey.arrowRight), isTrue);
      expect(review.current, 8);
    });

    testWidgets('after a decision', (tester) async {
      await open(tester);
      // The two after the first are decided, so it leads past them.
      for (final number in [2, 3]) {
        await tester.runAsync(
          () => review.controller.setFlagAt(number - 1, CullFlag.skip),
        );
      }
      await _ready(review, [1, 4]);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pump(advanceDelay);
      await tester.pump();
      expect(review.current, 4);
      expect(_pictures, findsOneWidget);
      expect(_decodedWidth(tester), greaterThan(256));
    });

    testWidgets('after the window changed its size', (tester) async {
      await open(tester);
      tester.view.physicalSize = const Size(1400, 900);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await _ready(review, [1, 2]);
      expect(await sharpAfter(tester, LogicalKeyboardKey.arrowRight), isTrue);
    });
  });

  group('zoom', () {
    late ReviewTester review;

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(1100, 760),
    }) async {
      review = await ReviewTester.pump(
        tester,
        folder: makeShoot(5),
        size: size,
        previews: (_) => preview,
      );
      await _ready(review, [1]);
    }

    testWidgets('a double-click goes to 100% right there and back',
        (tester) async {
      await open(tester);
      expect(_decodedWidth(tester), lessThan(1100));
      final at = tester.getCenter(find.byType(Stage)) + const Offset(200, 90);
      Offset underPointer() => _zoom(tester).toScene(
            at - tester.getTopLeft(find.byType(Stage)),
          );
      final before = underPointer();

      Future<void> doubleClick() async {
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await review.settle();
      }

      await doubleClick();
      expect(_zoom(tester).percent, 100);
      expect(find.text('100%'), findsOneWidget);
      expect(underPointer().dx, moreOrLessEquals(before.dx, epsilon: 1));
      expect(underPointer().dy, moreOrLessEquals(before.dy, epsilon: 1));

      await _ready(review, [1], full: true);
      expect(_decodedWidth(tester), 3000, reason: 'all there is to see');

      await doubleClick();
      expect(_zoom(tester).zoomed, isFalse);
      expect(find.text('100%'), findsNothing);
      expect(_decodedWidth(tester), lessThan(1100));
    });

    testWidgets('Space goes to 100% at the pointer', (tester) async {
      await open(tester);
      final stage = tester.getRect(find.byType(Stage));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      final at = stage.center - const Offset(250, 100);
      await mouse.moveTo(at);
      await tester.pump();
      final before = _zoom(tester).toScene(at - stage.topLeft);
      await review.press(LogicalKeyboardKey.space);
      final after = _zoom(tester).toScene(at - stage.topLeft);
      expect(_zoom(tester).percent, 100);
      expect(after.dx, moreOrLessEquals(before.dx, epsilon: 1));
      expect(after.dy, moreOrLessEquals(before.dy, epsilon: 1));
    });

    testWidgets('the wheel zooms, and dragging moves the photo',
        (tester) async {
      await open(tester);
      final center = tester.getCenter(find.byType(Stage));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -300),
        ),
      );
      await tester.pump();
      expect(_zoom(tester).scale, greaterThan(1.5));

      final before = _zoom(tester).value.getTranslation();
      await tester.dragFrom(
        center,
        const Offset(-60, -30),
        kind: PointerDeviceKind.mouse,
      );
      await review.settle();
      final after = _zoom(tester).value.getTranslation();
      expect(after.x, lessThan(before.x));
      expect(after.y, lessThan(before.y));
      expect(review.current, 1);
    });

    testWidgets('two fingers zoom', (tester) async {
      await open(tester, size: const Size(390, 844));
      final center = tester.getCenter(find.byType(Stage));
      final left = await tester.startGesture(center - const Offset(20, 0));
      final right = await tester.startGesture(center + const Offset(20, 0));
      for (var i = 0; i < 5; i++) {
        await left.moveBy(const Offset(-15, 0));
        await right.moveBy(const Offset(15, 0));
        await tester.pump();
      }
      await left.up();
      await right.up();
      await review.settle();
      expect(_zoom(tester).scale, greaterThan(1.5));
      expect(review.current, 1);
    });

    testWidgets('ends with the next photo, unless it is held', (tester) async {
      await open(tester);
      await review.press(LogicalKeyboardKey.space);
      await review.press(LogicalKeyboardKey.arrowRight);
      expect(_zoom(tester).zoomed, isFalse);

      await review.press(LogicalKeyboardKey.space);
      await tester.dragFrom(
        tester.getCenter(find.byType(Stage)),
        const Offset(-300, 120),
        kind: PointerDeviceKind.mouse,
      );
      await review.press(LogicalKeyboardKey.keyL);
      expect(find.text('Zoom held'), findsOneWidget);
      await _ready(review, [2, 3], full: true);
      final held = _zoom(tester).value.clone();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(review.current, 3);
      expect(_zoom(tester).value, held);
      expect(
        _decodedWidth(tester),
        3000,
        reason: 'a burst is compared by going back and forth without waiting',
      );
      expect(find.text('Zoom held'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);

      // Also while deciding on one after the other.
      await review.press(LogicalKeyboardKey.keyK);
      expect(review.current, 4);
      expect(_zoom(tester).value, held);

      await tester.tap(find.text('Zoom held'));
      await tester.pump();
      expect(_zoom(tester).zoomed, isTrue, reason: 'only for the next photo');
      await review.press(LogicalKeyboardKey.arrowRight);
      expect(_zoom(tester).zoomed, isFalse);
      expect(find.text('Zoom held'), findsNothing);
    });

    testWidgets('stays with the photo when R shows its other file',
        (tester) async {
      // What the RAW files of many cameras hold is smaller than the JPG.
      final small = await tester.runAsync(() => makePreview(1500, 1000));
      review = await ReviewTester.pump(
        tester,
        folder: makeShoot(3),
        previews: (path) => switch (p.basename(path)) {
          'DSC0002.ARW' => Completer<Never>().future,
          final name => name.endsWith('.ARW') ? small : preview,
        },
      );
      await _ready(review, [1]);
      final stage = tester.getRect(find.byType(Stage));
      await tester.tapAt(stage.center + const Offset(200, 90));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(stage.center + const Offset(200, 90));
      await review.settle();
      await _ready(review, [1], full: true);
      final zoomed = _zoom(tester).value.clone();
      expect(_zoom(tester).percent, 100);

      await review.press(LogicalKeyboardKey.keyR);
      await _ready(review, [1], full: true);
      expect(_zoom(tester).percent, 200);
      expect(_zoom(tester).value, matrixMoreOrLessEquals(zoomed, epsilon: 1));

      // Another photo is shown at the same percentage, also when only its
      // second file can be read.
      await review.press(LogicalKeyboardKey.keyL);
      await review.press(LogicalKeyboardKey.arrowRight);
      await review.press(LogicalKeyboardKey.keyR);
      await _ready(review, [2], full: true);
      expect(_zoom(tester).percent, 200);
    });

    for (final (size, hasWords, hasKey) in const [
      (Size(1100, 760), true, true),
      (Size(740, 360), true, false),
      (Size(667, 375), false, false),
      (Size(568, 320), false, false),
    ]) {
      testWidgets(
          'is noted as far as there is room for large text, in a window '
          '${size.width.round()} wide', (tester) async {
        final semantics = tester.ensureSemantics();
        final review = await ReviewTester.pump(
          tester,
          inApp: true,
          folder: makeShoot(2),
          size: size,
          textScale: 2,
          previews: (_) => preview,
        );
        await review.settle();
        await review.press(LogicalKeyboardKey.space);
        for (final (words, tip) in [
          ('Hold zoom', 'Show the next photos at this zoom and position'),
          ('Zoom held', 'Let the next photo open in full again'),
        ]) {
          // Whatever overflows fails the test by itself.
          expect(find.text('100%'), findsOneWidget);
          final button = find.byTooltip(tip);
          Finder inside(Finder what) =>
              find.descendant(of: button, matching: what);
          expect(inside(find.text(words)), hasWords ? findsOne : findsNothing);
          expect(inside(find.byType(KeyCap)), hasKey ? findsOne : findsNothing);
          expect(find.semantics.byLabel(RegExp(words)), findsOne);
          await tester.tap(button);
          await review.settle();
        }
        semantics.dispose();
      });
    }

    testWidgets('is held across the contact sheet', (tester) async {
      await open(tester);
      await review.press(LogicalKeyboardKey.space);
      await review.press(LogicalKeyboardKey.keyL);
      final held = _zoom(tester).value.clone();
      await review.press(LogicalKeyboardKey.keyG);
      await review.press(LogicalKeyboardKey.arrowRight);
      await review.press(LogicalKeyboardKey.enter);
      expect(review.current, 2);
      expect(_zoom(tester).value, held);
    });

    testWidgets('jumps without moving when animations are off', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(_zoom(tester).percent, 100);
    });
  });

  group('photos in full size are given back', () {
    late ReviewTester review;
    late StageImages images;

    /// The numbers of the photos that are held in full size.
    Set<int> inFull() => {
          for (final (i, photo) in review.state.pairs.indexed)
            if (images.photo(photo.jpg!.path).value.full != null) i + 1,
        };

    /// Holds the zoom, so that the next photos are decoded in full as well.
    Future<void> zoomIn(WidgetTester tester) async {
      review = await ReviewTester.pump(
        tester,
        inApp: true,
        folder: makeShoot(5),
        previews: (_) => preview,
      );
      images = tester.widget<Stage>(find.byType(Stage)).images;
      await review.press(LogicalKeyboardKey.space);
      await review.press(LogicalKeyboardKey.keyL);
      await _ready(review, [1, 2, 3], full: true);
    }

    Future<void> leaveAndComeBack(
      WidgetTester tester, {
      required void Function() leave,
      required void Function() comeBack,
    }) async {
      await zoomIn(tester);
      final before = [
        for (final photo in review.state.pairs.take(3))
          images.photo(photo.jpg!.path).value.full!,
      ];
      leave();
      await review.settle();
      expect(inFull(), isEmpty);
      expect(before.every((image) => image.debugDisposed), isTrue);
      await review.catchUp();
      expect(inFull(), isEmpty, reason: 'nobody can see them');

      comeBack();
      await review.settle();
      expect(_decodedWidth(tester), greaterThan(256), reason: 'at once');
      await _ready(review, [1, 2, 3], full: true);
      expect(_decodedWidth(tester), 3000);
    }

    testWidgets('on the contact sheet', (tester) async {
      await leaveAndComeBack(
        tester,
        leave: () => review.controller.setLayout(ReviewLayout.sheet),
        comeBack: () => review.controller.setLayout(ReviewLayout.single),
      );
    });

    testWidgets('on the Sort screen', (tester) async {
      ShellController tabs() =>
          review.container.read(shellTabProvider.notifier);
      await leaveAndComeBack(
        tester,
        leave: () => tabs().show(ShellTab.sort),
        comeBack: () => tabs().show(ShellTab.review),
      );
    });

    testWidgets('when the system asks for memory', (tester) async {
      await zoomIn(tester);
      final repository = review.container.read(previewRepositoryProvider);
      final path = review.state.pairs.first.jpg!.path;
      await tester.runAsync(() => repository.load(path));
      expect(repository.peek(path), isNotNull);

      tester.binding.handleMemoryPressure();
      await review.catchUp();
      expect(inFull(), {1}, reason: 'it is on the screen');
      expect(_decodedWidth(tester), 3000);
      expect(repository.peek(path), isNull);
      for (final number in [2, 3]) {
        final photo = review.state.pairs[number - 1].jpg!.path;
        expect(images.photo(photo).value.sharp, isFalse);
      }

      // Needed again.
      await review.press(LogicalKeyboardKey.arrowRight);
      await _ready(review, [2, 3, 4], full: true);
      expect(_decodedWidth(tester), 3000);

      // In sight is only the small version now.
      await review.press(LogicalKeyboardKey.space);
      tester.binding.handleMemoryPressure();
      await review.catchUp();
      expect(inFull(), isEmpty);
      expect(_decodedWidth(tester), inExclusiveRange(256, 3000));
    });
  });

  testWidgets('a photo that was loading as the screen was left is there later',
      (tester) async {
    final read = Completer<PreviewData?>();
    final review = await ReviewTester.pump(
      tester,
      inApp: true,
      folder: makeShoot(1),
      previews: (_) => read.future,
    );
    final tabs = review.container.read(shellTabProvider.notifier)
      ..show(ShellTab.sort);
    await review.settle();
    read.complete(preview);
    await review.catchUp();
    tabs.show(ShellTab.review);
    await review.settle();
    await _ready(review, [1]);
    expect(_decodedWidth(tester), greaterThan(256));
    expect(_zoom(tester).percent, isNotNull, reason: 'it knows the size');
  });

  group('swiping', () {
    Future<ReviewTester> open(WidgetTester tester) => ReviewTester.pump(
          tester,
          folder: makeShoot(3),
          size: const Size(390, 844),
        );

    Future<void> swipe(WidgetTester tester, double dx, {double speed = 900}) =>
        tester.flingFrom(
          tester.getCenter(find.byType(Stage)),
          Offset(dx, 0),
          speed,
        );

    testWidgets('moves between the photos', (tester) async {
      final review = await open(tester);
      await swipe(tester, -150);
      await review.settle();
      expect(review.current, 2);
      await swipe(tester, 150);
      await review.settle();
      expect(review.current, 1);
      expect(review.state.decidedCount, 0);
    });

    testWidgets('ends where the shoot ends', (tester) async {
      final review = await open(tester);
      await swipe(tester, 150);
      await review.settle();
      expect(review.current, 1);
      review.controller.last();
      await review.settle();
      await swipe(tester, -150);
      await review.settle();
      expect(review.current, 3);
    });

    testWidgets('a short one falls back', (tester) async {
      final review = await open(tester);
      final finger =
          await tester.startGesture(tester.getCenter(find.byType(Stage)));
      for (var i = 0; i < 5; i++) {
        await finger.moveBy(const Offset(-14, 0));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await finger.up();
      await review.settle();
      expect(review.current, 1);
    });

    testWidgets('moves the photo instead while it is zoomed', (tester) async {
      final review = await open(tester);
      await review.press(LogicalKeyboardKey.space);
      final before = _zoom(tester).value.getTranslation().x;
      await swipe(tester, -150);
      await review.settle();
      expect(review.current, 1);
      expect(_zoom(tester).value.getTranslation().x, lessThan(before));
    });

    testWidgets('a decision while a photo slides in is about that photo',
        (tester) async {
      final review = await open(tester);
      await swipe(tester, -150);
      await tester.pump();
      await tester.tap(find.text('Keep'));
      await review.settle();
      expect(review.decisionOn(1), CullFlag.undecided);
      expect(review.decisionOn(2), CullFlag.keep);
    });
  });

  testWidgets('the edges lead to the previous and the next photo',
      (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(3));
    final stage = tester.getRect(find.byType(Stage));
    final next = find.byTooltip('Next photo');
    final previous = find.byTooltip('Previous photo');
    double opacity(Finder button) => tester
        .widget<AnimatedOpacity>(
          find.ancestor(of: button, matching: find.byType(AnimatedOpacity)),
        )
        .opacity;

    expect(previous, findsNothing, reason: 'there is none');
    expect(opacity(next), 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: stage.center);
    await tester.pump();
    expect(opacity(next), 0);
    await mouse.moveTo(stage.centerRight - const Offset(30, 0));
    await review.settle();
    expect(opacity(next), 1);

    await tester.tap(next, kind: PointerDeviceKind.mouse);
    await review.settle();
    await tester.tap(next, kind: PointerDeviceKind.mouse);
    await review.settle();
    expect(review.current, 3);
    expect(next, findsNothing);

    await mouse.moveTo(stage.centerLeft + const Offset(30, 0));
    await review.settle();
    await tester.tap(previous, kind: PointerDeviceKind.mouse);
    await review.settle();
    expect(review.current, 2);
  });

  testWidgets('a decision shows on the photo before the next one appears',
      (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(3));
    Finder mark(String word) =>
        find.descendant(of: find.byType(Stage), matching: find.text(word));

    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump();
    expect(mark('Skipped'), findsOneWidget);
    expect(review.current, 1);
    await tester.pump(advanceDelay);
    await tester.pump();
    expect(review.current, 2);
    expect(mark('Skipped'), findsNothing);

    // The mark stays with a photo that was decided before.
    await review.press(LogicalKeyboardKey.arrowLeft);
    expect(mark('Skipped'), findsOneWidget);
    await review.press(LogicalKeyboardKey.keyU);
    expect(mark('Skipped'), findsNothing);
  });

  testWidgets('the mark of a decision stays in the corner of the photo',
      (tester) async {
    final upright = await tester.runAsync(() => makePreview(2000, 3000));
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(3, decisions: {1: 'keep', 2: 'keep', 3: 'skip'}),
      previews: (path) => path.contains(nameOf(3)) ? upright : preview,
    );
    void expectInCorner(String word) {
      final mark = find.descendant(
        of: find.byType(Stage),
        matching: find.text(word),
      );
      final photo = tester.getRect(_pictures);
      final corner = tester.getTopLeft(mark) - photo.topLeft;
      expect(photo.width, lessThan(tester.getSize(find.byType(Stage)).width));
      expect(corner.dx, inInclusiveRange(12, 60));
      expect(corner.dy, inInclusiveRange(12, 60));
    }

    await _ready(review, [1]);
    expectInCorner('Kept');

    tester.view.physicalSize = const Size(1500, 700);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await _ready(review, [1]);
    expectInCorner('Kept');

    await review.press(LogicalKeyboardKey.end);
    await _ready(review, [3]);
    expectInCorner('Skipped');
  });

  group('without a usable preview', () {
    testWidgets('a pair leads to its other file', (tester) async {
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(2),
        previews: (path) => path.endsWith('.ARW') ? null : preview,
      );
      await review.press(LogicalKeyboardKey.keyR);
      final problem = find.text('This RAW file has no preview to show');
      await review.catchUp(() => problem.evaluate().isNotEmpty);
      expect(problem, findsOneWidget);
      expect(find.text('Loading the sharp version'), findsNothing);

      await review.press(LogicalKeyboardKey.keyK);
      expect(review.decisionOn(1), CullFlag.keep);

      await tester.tap(find.text('Show the JPG'));
      expect(review.state.source, PhotoSource.jpg);
      await _ready(review, [2]);
      expect(problem, findsNothing);
      expect(_decodedWidth(tester), greaterThan(256));
    });

    testWidgets('a photo is given another try when it is looked at',
        (tester) async {
      var connected = false;
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(2),
        previews: (path) => connected || path.contains(nameOf(1))
            ? preview
            : Future.error(Exception('No such device')),
      );
      final images = tester.widget<Stage>(find.byType(Stage)).images;
      final next = images.photo(review.state.pairs[1].jpg!.path);
      await review.catchUp(() => next.value.unavailable);
      expect(next.value.unavailable, isTrue);

      // The drive is back before the person gets to the photo.
      connected = true;
      await review.press(LogicalKeyboardKey.arrowRight);
      await _ready(review, [2]);
      expect(find.text('This JPG can’t be shown'), findsNothing);
      expect(_decodedWidth(tester), greaterThan(256));
    });

    testWidgets('a file that can’t be read is not called one without',
        (tester) async {
      var connected = false;
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(3, rawOnly: {1}, jpgOnly: {2}),
        previews: (path) => connected
            ? preview
            : Future.error(PathNotFoundException(path, const OSError('Gone'))),
      );
      for (final (kind, hasOther) in [
        ('RAW file', false),
        ('JPG', false),
        ('JPG', true),
      ]) {
        final problem = find.text('This $kind can’t be read');
        await review.catchUp(() => problem.evaluate().isNotEmpty);
        expect(problem, findsOneWidget);
        expect(
          find.text('It may have been moved, or its drive may be disconnected.'),
          findsOneWidget,
        );
        expect(find.textContaining('preview'), findsNothing);
        expect(find.textContaining('Gone'), findsNothing);
        expect(find.text('Show the RAW'), hasOther ? findsOne : findsNothing);
        if (!hasOther) await review.press(LogicalKeyboardKey.arrowRight);
      }

      // Still not there.
      await tester.tap(find.text('Try again'));
      await review.catchUp();
      expect(find.text('This JPG can’t be read'), findsOneWidget);

      connected = true;
      await tester.tap(find.text('Try again'));
      await _ready(review, [3]);
      expect(find.text('This JPG can’t be read'), findsNothing);
      expect(_decodedWidth(tester), greaterThan(256));
    });
  });

  testWidgets('a photo that is only a RAW or a JPG offers no switch',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(3, rawOnly: {1}, jpgOnly: {2}),
    );
    SegmentedButton<PhotoSource> files() => tester.widget(
          find.byWidgetPredicate((w) => w is SegmentedButton<PhotoSource>),
        );

    expect(find.text('ARW only'), findsOneWidget);
    expect(find.byTooltip('This photo has no JPG'), findsOneWidget);
    expect(files().selected, {PhotoSource.raw});
    expect(files().onSelectionChanged, isNull);
    await review.press(LogicalKeyboardKey.keyR);
    expect(
      review.state.source,
      PhotoSource.jpg,
      reason: 'nobody would see that the next photo is shown from its RAW',
    );

    await review.press(LogicalKeyboardKey.arrowRight);
    expect(find.text('JPG only'), findsOneWidget);
    expect(find.byTooltip('This photo has no RAW file'), findsOneWidget);
    expect(files().selected, {PhotoSource.jpg});
    expect(files().onSelectionChanged, isNull);

    await review.press(LogicalKeyboardKey.arrowRight);
    expect(find.text('ARW + JPG'), findsOneWidget);
    await tester.tap(find.text('RAW'));
    await review.settle();
    expect(review.state.source, PhotoSource.raw);
  });
}
