import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/ui/review/details_bar.dart';
import 'package:photo_sorter/ui/review/shoot_map.dart';
import 'package:photo_sorter/ui/review/thumbnail.dart';
import 'package:photo_sorter/ui/review/top_bar.dart';

import 'harness.dart';

/// The widgets that were built again because of one key.
class _Rebuilt {
  _Rebuilt(this._elements);

  final List<Element> _elements;

  int get total => _elements.length;
  int get thumbnails => _elements.where((e) => e.widget is Thumbnail).length;

  int within<T extends Widget>() => _elements
      .where((e) => e.findAncestorWidgetOfExactType<T>() != null)
      .length;
}

void main() {
  setUpAll(loadAppFonts);

  /// Presses [key] and counts up to the frame that shows what it did.
  Future<T> rebuiltBy<T>(
    WidgetTester tester,
    LogicalKeyboardKey key,
    T Function(_Rebuilt rebuilt) check,
  ) async {
    final elements = <Element>[];
    debugOnRebuildDirtyWidget = (element, _) => elements.add(element);
    try {
      await tester.sendKeyEvent(key);
      await tester.pump();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    return check(_Rebuilt(elements));
  }

  testWidgets('a key rebuilds only what it changes', (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(3000, decisions: {1: 'keep', 2: 'skip'}),
      size: const Size(1280, 860),
    );
    // The first key of all makes every control show its keyboard focus.
    await review.press(LogicalKeyboardKey.arrowRight);

    await rebuiltBy(tester, LogicalKeyboardKey.arrowRight, (rebuilt) {
      expect(rebuilt.within<ReviewTopBar>(), 0);
      expect(rebuilt.thumbnails, 2, reason: 'the one before and the one now');
      expect(rebuilt.total, lessThan(80));
    });
    await review.settle();

    // A decision also changes two counts, a button and the map.
    await rebuiltBy(tester, LogicalKeyboardKey.keyK, (rebuilt) {
      expect(rebuilt.within<ReviewTopBar>(), greaterThan(0));
      expect(rebuilt.within<DetailsBar>(), greaterThan(0));
      expect(rebuilt.within<ShootMap>(), greaterThan(0));
      expect(rebuilt.thumbnails, 1);
      expect(rebuilt.total, lessThan(200));
    });
    await review.settle();
  });

  testWidgets('on the contact sheet too', (tester) async {
    final review = await ReviewTester.pump(
      tester,
      folder: makeShoot(3000),
      size: const Size(1280, 860),
      prefs: {'contactSheet': true},
    );
    await review.press(LogicalKeyboardKey.arrowRight);
    expect(find.byType(Thumbnail).evaluate().length, greaterThan(20));

    await rebuiltBy(tester, LogicalKeyboardKey.arrowRight, (rebuilt) {
      expect(rebuilt.within<ReviewTopBar>(), 0);
      expect(rebuilt.thumbnails, 2);
      expect(rebuilt.total, lessThan(80));
    });
    await rebuiltBy(tester, LogicalKeyboardKey.keyK, (rebuilt) {
      expect(rebuilt.thumbnails, 1);
      expect(rebuilt.total, lessThan(200));
    });
    await review.settle();
    expect(review.state.layout, ReviewLayout.sheet);
  });
}
