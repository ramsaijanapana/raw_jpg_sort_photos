import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/shoot_map.dart';
import 'package:photo_sorter/ui/theme.dart';

import 'harness.dart';

final _strip = find
    .descendant(
      of: find.byType(ShootMap),
      matching: find.byWidgetPredicate((widget) => widget is GestureDetector),
    )
    .first;

/// What is painted on the strip, pixel for pixel.
class _Pixels {
  _Pixels(this._bytes, this._width, this._area);

  final ByteData _bytes;
  final int _width;
  final Rect _area;

  static Future<_Pixels> of(WidgetTester tester) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final window = tester.view.physicalSize;
    final bytes = await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & window);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!;
    });
    return _Pixels(bytes!, window.width.toInt(), tester.getRect(_strip));
  }

  /// Whether [color] shows anywhere over the photos from [from] to [to] of
  /// [total].
  bool shows(
    Color color, {
    required int from,
    required int to,
    required int total,
  }) {
    final left = _area.left + _area.width * (from - 1) / total;
    final right = _area.left + _area.width * to / total;
    for (var y = _area.top.ceil(); y < _area.bottom.floor(); y++) {
      for (var x = left.floor(); x < right.ceil(); x++) {
        if (_isClose(_at(x, y), color)) return true;
      }
    }
    return false;
  }

  Color _at(int x, int y) {
    final i = (y * _width + x) * 4;
    return Color.fromARGB(
      255,
      _bytes.getUint8(i),
      _bytes.getUint8(i + 1),
      _bytes.getUint8(i + 2),
    );
  }

  static bool _isClose(Color a, Color b) =>
      (a.r - b.r).abs() < 0.06 &&
      (a.g - b.g).abs() < 0.06 &&
      (a.b - b.b).abs() < 0.06;
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('shows every single decision, even among 3,000 photos',
      (tester) async {
    await ReviewTester.pump(
      tester,
      folder: makeShoot(3000, decisions: {
        for (var i = 1; i <= 600; i++) i: 'keep',
        for (var i = 2401; i <= 3000; i++) i: 'skip',
        // One decision among photos of every other kind.
        300: 'skip',
        1500: 'keep',
        1800: 'skip',
        2700: 'keep',
      }),
    );
    final map = await _Pixels.of(tester);
    bool shows(Color color, int photo) =>
        map.shows(color, from: photo - 8, to: photo + 8, total: 3000);

    expect(shows(AppColors.skip, 300), isTrue);
    expect(shows(AppColors.keep, 1500), isTrue);
    expect(shows(AppColors.skip, 1800), isTrue);
    expect(shows(AppColors.keep, 2700), isTrue);
    // And nothing that is not there.
    expect(shows(AppColors.skip, 100), isFalse);
    expect(shows(AppColors.keep, 1000), isFalse);
    expect(shows(AppColors.skip, 1500), isFalse);
  });

  testWidgets('covers the whole shoot and dims what the filter hides',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(40, decisions: {
        for (var i = 1; i <= 10; i++) i: 'keep',
        for (var i = 11; i <= 20; i++) i: 'skip',
      }),
    );
    // Away from the marker, which is on the first undecided photo.
    Future<(bool kept, bool skipped)> bright() async {
      final map = await _Pixels.of(tester);
      return (
        map.shows(AppColors.keep, from: 2, to: 9, total: 40),
        map.shows(AppColors.skip, from: 12, to: 19, total: 40),
      );
    }

    expect(await bright(), (true, true));
    review.controller.setFilter(CullFilter.keep);
    await review.settle();
    expect(await bright(), (true, false));
    review.controller.setFilter(CullFilter.skip);
    await review.settle();
    expect(await bright(), (false, true));
    review.controller.setFilter(CullFilter.undecided);
    await review.settle();
    expect(await bright(), (false, false));
  });

  testWidgets('a click and a drag move through the shoot', (tester) async {
    final review = await ReviewTester.pump(tester, folder: makeShoot(200));
    final strip = tester.getRect(_strip);
    Offset at(int photo) => Offset(
          strip.left + strip.width * (photo - 0.5) / 200,
          strip.center.dy,
        );

    await tester.tapAt(at(120));
    await tester.pump();
    expect(review.current, 120);

    final drag = await tester.startGesture(at(40));
    await tester.pump();
    expect(review.current, 40);
    for (final photo in [60, 90, 150]) {
      await drag.moveTo(at(photo));
      await tester.pump();
      expect(review.current, photo);
    }
    await drag.moveTo(strip.centerRight + const Offset(80, 0));
    await tester.pump();
    expect(review.current, 200);
    await drag.up();
    await review.settle();
    expect(review.state.decidedCount, 0);
  });

  testWidgets('leads to the nearest photo that passes the filter',
      (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(200, decisions: {20: 'keep', 100: 'keep'}),
    );
    review.controller.setFilter(CullFilter.keep);
    await review.settle();
    final strip = tester.getRect(_strip);
    for (final (photo, nearest) in [(5, 20), (50, 20), (70, 100), (190, 100)]) {
      await tester.tapAt(
        Offset(strip.left + strip.width * photo / 200, strip.center.dy),
      );
      await tester.pump();
      expect(review.current, nearest, reason: 'clicked at $photo');
    }

    // Where there is none, all photos come back rather than nothing
    // happening.
    review.controller.setFilter(CullFilter.skip);
    await review.settle();
    expect(tester.getRect(_strip), strip, reason: 'the map stays in place');
    await tester.tapAt(
      Offset(strip.left + strip.width * 149.5 / 200, strip.center.dy),
    );
    await review.settle();
    expect(review.state.filter, CullFilter.all);
    expect(review.current, 150);
  });

  testWidgets('says where the current photo is', (tester) async {
    final semantics = tester.ensureSemantics();
    final review = await ReviewTester.pump(tester, folder: makeShoot(1200));
    expect(find.text('1 / 1,200'), findsOneWidget);
    await review.press(LogicalKeyboardKey.end);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Position in the shoot')),
      // Matches exactly: a drag without a position would lead to the start.
      matchesSemantics(
        label: 'Position in the shoot',
        isSlider: true,
        value: 'Photo 1,200 of 1,200',
        decreasedValue: 'Photo 1,199 of 1,200',
        hasDecreaseAction: true,
        hasIncreaseAction: true,
      ),
    );
    semantics.dispose();
  });
}
