import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/ui/sort/sort_screen.dart';

import 'sort_support.dart';

/// High enough to show everything without scrolling. What is not painted does
/// not report that it overflows.
const _tall = 2400.0;

void main() {
  setUpAll(loadAppFonts);

  /// Shows every situation in turn, each at [size] and once more with all of it
  /// in view.
  Future<void> throughAll(
    WidgetTester tester,
    Size size,
    Future<void> Function(String situation) check, {
    bool alsoTall = true,
  }) async {
    final container = await pumpApp(tester, sort: const SortUiState());
    for (final MapEntry(:key, :value) in situations.entries) {
      for (final height in [size.height, if (alsoTall) _tall]) {
        resizeWindow(tester, Size(size.width, height));
        fakeSortOf(container).show(value);
        // Not until everything settles: the bar of a sort that is getting ready
        // never does.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await check(key);
      }
    }
  }

  /// No text of the screen may be cut off, and no word broken in two.
  void expectWholeTexts(WidgetTester tester, String situation) {
    final texts = find.descendant(
      of: find.byWidgetPredicate(
        (widget) =>
            widget is SortScreen ||
            widget is NavigationRail ||
            widget is NavigationBar,
      ),
      matching: find.byType(RichText),
    );
    for (final paragraph in tester.renderObjectList<RenderParagraph>(texts)) {
      final text = paragraph.text.toPlainText();
      final reason = '"$text" when $situation';
      expect(paragraph.didExceedMaxLines, isFalse, reason: reason);
      expect(
        paragraph.getMaxIntrinsicHeight(paragraph.size.width),
        lessThanOrEqualTo(paragraph.size.height + 0.01),
        reason: reason,
      );
      // In very large letters, a file name can be wider than the window.
      if (paragraph.textScaler.scale(1) > 1.3 && text.contains('.json')) {
        continue;
      }
      expect(
        paragraph.getMinIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(paragraph.size.width + 0.01),
        reason: reason,
      );
    }
  }

  const sizes = {
    'a small phone': Size(360, 640),
    'the smallest desktop window': Size(720, 600),
    'a laptop': Size(1100, 760),
    'a large screen': Size(1600, 1000),
    'a phone on its side': Size(844, 390),
  };
  for (final MapEntry(key: name, value: size) in sizes.entries) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('every situation fits $name with text at $scale',
          (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await throughAll(tester, size, (situation) async {
          expect(tester.takeException(), isNull, reason: situation);
          expectWholeTexts(tester, situation);
        });
      });
    }
  }

  testWidgets('large text fits a low phone on its side, between the bars of '
      'the system', (tester) async {
    tester.view.padding = const FakeViewPadding(left: 24, top: 24, bottom: 24);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await throughAll(tester, const Size(740, 360), alsoTall: false,
        (situation) async {
      expect(tester.takeException(), isNull, reason: situation);
      expectWholeTexts(tester, situation);
    });
  });

  testWidgets('on a phone, everything to tap is large enough and has a name',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await throughAll(tester, const Size(360, _tall), (situation) async {
      await expectLater(
        tester,
        meetsGuideline(iOSTapTargetGuideline),
        reason: situation,
      );
      await expectLater(
        tester,
        meetsGuideline(labeledTapTargetGuideline),
        reason: situation,
      );
    });
    semantics.dispose();
  });
}
