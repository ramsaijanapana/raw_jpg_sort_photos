import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/contact_sheet.dart';
import 'package:photo_sorter/ui/review/review_screen.dart';
import 'package:photo_sorter/ui/review/stage.dart';
import 'package:photo_sorter/ui/theme.dart';
import 'package:photo_sorter/ui/widgets/key_cap.dart';

import 'harness.dart';

const _phones = [Size(360, 640), Size(390, 844)];
const _phonesSideways = [Size(667, 375), Size(844, 390)];

/// What is left of an upright phone for one of two apps that share its screen.
const _halfAPhone = Size(360, 420);
const _windows = [Size(720, 600), Size(1100, 760), Size(1600, 1000)];

/// A shoot with everything that takes up room: long names, photos of one name
/// and photos that are only a RAW or a JPG.
Directory _awkwardShoot() {
  final folder = makeShoot(30, rawOnly: {2}, jpgOnly: {3}, decisions: {
    for (var i = 4; i < 24; i++) i: i.isEven ? 'keep' : 'skip',
  });
  for (final name in [
    'A_VERY_LONG_NAME_THAT_A_CLIENT_CAME_UP_WITH_0001.ARW',
    'A_VERY_LONG_NAME_THAT_A_CLIENT_CAME_UP_WITH_0001.JPG',
  ]) {
    File(p.join(folder.path, name)).writeAsBytesSync([0]);
  }
  final parent = Directory(
    p.join(folder.path, 'A wedding in the mountains with a very long name'),
  )..createSync();
  for (final file in folder.listSync().whereType<File>()) {
    file.renameSync(p.join(parent.path, p.basename(file.path)));
  }
  return parent;
}

/// What a screen reader needs: a name and a role for everything that can be
/// pressed, and a way to press everything it calls a button.
Future<void> _expectUsableUnseen(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  final buttons = <String>[];
  for (final node in _nodes()) {
    final data = node.getSemanticsData();
    final flags = data.flagsCollection;
    final name = '${data.label} ${data.tooltip}'.trim();
    final tappable = data.hasAction(SemanticsAction.tap);
    if (tappable) expect(flags.isButton, isTrue, reason: '$name has no role');
    if (!flags.isButton || flags.isEnabled == Tristate.isFalse) continue;
    expect(tappable, isTrue, reason: '$name can’t be pressed');
    buttons.add(name);
  }
  expect(buttons, isNotEmpty);
}

/// What a screen reader gets to see, piece by piece.
Iterable<SemanticsNode> _nodes([bool Function(SemanticsData data)? test]) =>
    find.semantics
        .byPredicate(
          (node) =>
              !node.isMergedIntoParent &&
              (test?.call(node.getSemanticsData()) ?? true),
        )
        .evaluate();

void main() {
  setUpAll(loadAppFonts);

  for (final size in [
    ..._phones,
    ..._phonesSideways,
    _halfAPhone,
    ..._windows,
  ]) {
    for (final textScale in [1.0, 1.3, 2.0]) {
      final name = '${size.width.toInt()} x ${size.height.toInt()}'
          '${textScale == 1 ? '' : ', text at $textScale'}';

      testWidgets('$name: photos fit in every state', (tester) async {
        final review = await ReviewTester.pump(
          tester,
          inApp: true,
          folder: _awkwardShoot(),
          size: size,
          textScale: textScale,
        );
        // Whatever overflows fails the test by itself.
        for (final layout in ReviewLayout.values) {
          review.controller
            ..setLayout(layout)
            ..first();
          for (var i = 0; i < 4; i++) {
            await review.press(LogicalKeyboardKey.arrowRight);
          }
          for (final filter in CullFilter.values) {
            review.controller.setFilter(filter);
            await review.settle();
          }
        }
        review.controller
          ..setFilter(CullFilter.all)
          ..change((s) => s.copyWith(
                saveFailed: true,
                loading: true,
                notice: 'Some decisions could not be read. The damaged file '
                    'was kept as cull_session.damaged.json.',
              ));
        await review.settle();
        review.controller.change((s) => s.copyWith(
              saveFailed: false,
              loading: false,
              notice: null,
              flags: {for (final photo in s.pairs) photo.id: CullFlag.keep},
            ));
        await review.settle();
        expect(find.textContaining('photos are decided'), findsOneWidget);
        for (final filter in CullFilter.values) {
          review.controller.setFilter(filter);
          await review.settle();
        }
      });

      testWidgets('$name: the start fits', (tester) async {
        final recent = [
          for (var i = 0; i < 6; i++)
            Directory(
              p.join(
                makeShoot(1).path,
                'A wedding in the mountains with a very long name $i',
              ),
            )..createSync(),
        ];
        final review = await ReviewTester.pump(
          tester,
          inApp: true,
          size: size,
          textScale: textScale,
          prefs: {
            'lastCullDir': recent.first.path,
            'recentCullDirs': [for (final folder in recent) folder.path],
          },
        );
        expect(find.textContaining('Resume'), findsOneWidget);
        review.controller.change((s) => s.copyWith(
              error: '“${p.basename(recent.last.path)}” can’t be opened. It '
                  'may have been moved, or its drive may be disconnected.',
            ));
        await review.settle();
        await review.open(recent.last);
        expect(find.textContaining('No photos in'), findsOneWidget);
      });
    }
  }

  for (final size in _phonesSideways) {
    testWidgets(
        'a phone held sideways, ${size.width.toInt()} wide: '
        'most of the height goes to the photo', (tester) async {
      await ReviewTester.pump(
        tester,
        inApp: true,
        folder: makeShoot(3),
        size: size,
      );
      expect(
        tester.getSize(find.byType(Stage)).height,
        greaterThan(size.height / 2),
      );
    });
  }

  testWidgets('half a phone: most of the height goes to the photo',
      (tester) async {
    await ReviewTester.pump(
      tester,
      inApp: true,
      folder: makeShoot(3),
      size: _halfAPhone,
    );
    expect(
      tester.getSize(find.byType(Stage)).height,
      greaterThan(tester.getSize(find.byType(ReviewScreen)).height / 2),
    );
  });

  testWidgets('phone held sideways: Skip and Keep are where the thumbs are',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final review = await ReviewTester.pump(
      tester,
      inApp: true,
      folder: makeShoot(9),
      size: _phonesSideways.first,
    );
    for (final (layout, photos) in [
      (ReviewLayout.single, Stage),
      (ReviewLayout.sheet, ContactSheet),
    ]) {
      review.controller.setLayout(layout);
      await review.settle();
      final skip = tester.getRect(find.widgetWithText(FilledButton, 'Skip'));
      final keep = tester.getRect(find.widgetWithText(FilledButton, 'Keep'));
      final between = tester.getRect(find.byType(photos));
      expect(skip.right, lessThan(between.left));
      expect(keep.left, greaterThan(between.right));
      expect(skip.shortestSide, greaterThan(80));
      expect(keep.shortestSide, greaterThan(80));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await _expectUsableUnseen(tester);
    }
    semantics.dispose();
  });

  testWidgets('phone held sideways: everything can be reached', (tester) async {
    final earlier = makeShoot(1);
    final review = await ReviewTester.pump(
      tester,
      inApp: true,
      folder: makeShoot(9),
      size: _phonesSideways.first,
      prefs: {
        'recentCullDirs': [earlier.path],
      },
    );
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await review.settle();
    }

    await tap(find.byTooltip('Show the RAW'));
    expect(review.state.source, PhotoSource.raw);
    await tap(find.text('Skip'));
    await tap(find.byTooltip('Undo the last decision'));
    expect(review.decisionOn(1), CullFlag.undecided);
    await tap(find.text('Keep'));
    expect(review.decisionOn(1), CullFlag.keep);

    await tap(find.byTooltip('Choose which photos to show'));
    await tap(find.text('Kept'));
    expect(review.state.filter, CullFilter.keep);
    await tap(find.byTooltip('Contact sheet'));
    expect(review.state.layout, ReviewLayout.sheet);

    await tap(find.textContaining('Export'));
    expect(find.byType(Dialog), findsOneWidget);
    await tester.pump(doubleClickTime);
    await review.press(LogicalKeyboardKey.escape);

    await tap(find.byTooltip(review.state.dir!.path));
    await tap(find.text(p.basename(earlier.path)));
    await review.opened(earlier);
  });

  testWidgets('turning the phone keeps the place in the sheet and what was '
      'closed', (tester) async {
    final review = await ReviewTester.pump(
      tester,
      inApp: true,
      folder: makeShoot(90, decisions: {
        for (var i = 1; i <= 90; i++) i: 'keep',
      }),
      size: _phones.last,
    );
    review.controller.setLayout(ReviewLayout.sheet);
    await tester.tap(find.byTooltip('Dismiss'));
    await review.settle();
    await tester.drag(find.byType(ContactSheet), const Offset(0, -600));
    await review.settle();
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ContactSheet),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(position().pixels, greaterThan(100));
    final sheet = tester.state(find.byType(ContactSheet));

    tester.view.physicalSize = _phonesSideways.last;
    await review.settle();
    expect(tester.state(find.byType(ContactSheet)), same(sheet));
    expect(position().pixels, greaterThan(100));
    expect(find.textContaining('photos are decided'), findsNothing);
  });

  testWidgets('turning the phone while a menu is open leaves the choice',
      (tester) async {
    final earlier = makeShoot(2);
    final review = await ReviewTester.pump(
      tester,
      inApp: true,
      folder: makeShoot(9),
      size: _phones.last,
      prefs: {
        'recentCullDirs': [earlier.path],
      },
    );
    Future<void> choose(String menu, String choice, {required Size on}) async {
      await tester.tap(find.byTooltip(menu));
      await review.settle();
      tester.view.physicalSize = on;
      await review.settle();
      await tester.tap(find.text(choice).last);
      await review.settle();
    }

    await choose(
      review.state.dir!.path,
      p.basename(earlier.path),
      on: _phonesSideways.last,
    );
    await review.opened(earlier);
    expect(review.state.dir!.path, earlier.path);
    await choose(
      'Choose which photos to show',
      'To decide',
      on: _phones.last,
    );
    expect(review.state.filter, CullFilter.undecided);
  });

  testWidgets('phone: messages leave room for the photo and can all be read',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      inApp: true,
      folder: makeShoot(3),
      size: _phones.first,
      textScale: 1.3,
    );
    review.controller.change((s) => s.copyWith(
          saveFailed: true,
          notice: 'Some decisions could not be read. The damaged file was kept '
              'as cull_session.damaged.json.',
        ));
    await review.settle();
    expect(tester.getSize(find.byType(Stage)).height, greaterThan(80));

    await tester.ensureVisible(find.byTooltip('Dismiss'));
    await review.settle();
    await tester.tap(find.byTooltip('Dismiss'));
    await review.settle();
    expect(review.state.notice, isNull);
  });

  testWidgets('phone: keeping, skipping and moving on are easy to hit',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(9),
      size: _phones.first,
    );
    for (final layout in ReviewLayout.values) {
      review.controller.setLayout(layout);
      await review.settle();
      // Asks for 44 by 44, which is also what the app aims for.
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await _expectUsableUnseen(tester);
    }

    await tester.tap(find.text('Keep'));
    await review.settle();
    await tester.tap(find.text('Skip'));
    await review.settle();
    expect(review.decisionOn(1), CullFlag.keep);
    expect(review.decisionOn(2), CullFlag.skip);
    await tester.tap(find.byTooltip('Undo the last decision'));
    await review.settle();
    expect(review.decisionOn(2), CullFlag.undecided);

    review.controller.setLayout(ReviewLayout.single);
    await review.settle();
    await tester.tap(find.byTooltip('Show the RAW'));
    expect(review.state.source, PhotoSource.raw);

    // Holding the zoom does not ask for a key that a phone lacks.
    await review.press(LogicalKeyboardKey.space);
    expect(find.text('Hold zoom'), findsOneWidget);
    expect(find.byType(KeyCap), findsNothing);
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('the help shows all keys at once in a small window',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(3),
      size: const Size(720, 600),
    );
    for (final layout in ReviewLayout.values) {
      expect(review.state.layout, layout);
      await tester.tap(find.byTooltip('Keyboard shortcuts (?)'));
      await review.settle();
      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      expect(position.maxScrollExtent, 0, reason: layout.name);
      await tester.tap(find.text('Close'));
      await review.settle();
      await review.press(LogicalKeyboardKey.keyG);
    }
  });

  group('with a screen reader', () {
    testWidgets('every control can be used', (tester) async {
      final semantics = tester.ensureSemantics();
      final earlier = makeShoot(1);
      final review = await ReviewTester.pump(
        tester,
        prefs: {
          'recentCullDirs': [earlier.path],
        },
      );
      await _expectUsableUnseen(tester);

      await review.open(makeShoot(9));
      for (final layout in ReviewLayout.values) {
        review.controller.setLayout(layout);
        await review.settle();
        await _expectUsableUnseen(tester);
      }
      tester.semantics.tap(find.semantics.byLabel('Kept, 0 photos'));
      await review.settle();
      expect(review.state.filter, CullFilter.keep);
      await _expectUsableUnseen(tester);
      semantics.dispose();
    });

    testWidgets('a button says why it can’t be pressed', (tester) async {
      final semantics = tester.ensureSemantics();
      await ReviewTester.pump(tester, folder: makeShoot(9));
      final export = _nodes((data) => data.label == 'Export kept').single;
      expect(export.getSemanticsData().tooltip, 'Keep a photo first');
      semantics.dispose();
    });

    testWidgets('the next photo and its decision are found', (tester) async {
      final semantics = tester.ensureSemantics();
      final review = await ReviewTester.pump(
        tester,
        folder: makeShoot(9, decisions: {2: 'keep'}),
      );
      Tristate selected(String button) =>
          // The second line is the key that is drawn on the button.
          _nodes((data) => data.label.split('\n').first == button)
              .single
              .getSemanticsData()
              .flagsCollection
              .isSelected;

      expect(selected('Keep'), Tristate.isFalse);
      // The arrow at the edge is only drawn while the pointer is near.
      final next = _nodes((data) => data.tooltip == 'Next photo').single;
      next.owner!.performAction(next.id, SemanticsAction.tap);
      await review.settle();
      expect(review.current, 2, reason: 'one photo on, and not two');
      expect(selected('Keep'), Tristate.isTrue);
      expect(selected('Skip'), Tristate.isFalse);
      semantics.dispose();
    });
  });

  for (final size in [_phones.first, _windows.first]) {
    testWidgets('${size.width.toInt()} px: the name comes before the exposure',
        (tester) async {
      await ReviewTester.pump(tester, folder: makeShoot(3), size: size);
      final name = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(nameOf(1)),
          matching: find.byType(RichText),
        ),
      );
      expect(name.size.width, name.getMaxIntrinsicWidth(double.infinity));
      expect(find.text('1/500s'), findsOneWidget);
    });
  }

  testWidgets('a long name keeps its end', (tester) async {
    final folder = makeShoot(0);
    File(p.join(folder.path, 'A_VERY_LONG_NAME_FROM_A_CLIENT_0042.JPG'))
        .writeAsBytesSync([0]);
    await ReviewTester.pump(tester, folder: folder, size: _phones.first);
    final name = find.textContaining(RegExp(r'^A_.*….*_0042$'));
    expect(name, findsOneWidget);
    expect(
      tester.getRect(name).right,
      lessThan(tester.getRect(find.text('JPG only')).left),
    );
  });
}
