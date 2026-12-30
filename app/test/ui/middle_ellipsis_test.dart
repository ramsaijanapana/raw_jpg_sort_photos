import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/ui/theme.dart';
import 'package:photo_sorter/ui/widgets/middle_ellipsis.dart';

import 'sort_support.dart';

void main() {
  setUpAll(loadAppFonts);

  /// What is left of [text] on [width], after checking that it fits there.
  Future<String> shownOf(
    WidgetTester tester,
    String text,
    double width,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: width,
            child: MiddleEllipsis(text, style: DataText.medium),
          ),
        ),
      ),
    );
    final line = find.descendant(
      of: find.byType(MiddleEllipsis),
      matching: find.byType(Text),
    );
    final shown = tester.widget<Text>(line).data!;
    final painter = TextPainter(
      text: TextSpan(text: shown, style: DataText.medium),
      textDirection: TextDirection.ltr,
    )..layout();
    expect(painter.width, lessThanOrEqualTo(width));
    painter.dispose();
    return shown;
  }

  testWidgets('leaves alone what fits', (tester) async {
    expect(await shownOf(tester, 'DSC04207.ARW', 200), 'DSC04207.ARW');
    expect(find.byType(Tooltip), findsNothing);
  });

  testWidgets('keeps the end, which tells one photo from the next',
      (tester) async {
    const name = '2024-09-12 Wedding at the old lighthouse DSC04207.ARW';
    final shown = await shownOf(tester, name, 160);
    expect(shown, startsWith('2024'));
    expect(shown, endsWith('DSC04207.ARW'));
    expect(shown, contains('…'));

    expect(
      await shownOf(tester, name.replaceFirst('4207', '4208'), 160),
      isNot(shown),
    );
  });

  testWidgets('shows as much as there is room for', (tester) async {
    for (final name in [
      '2024-09-12 Wedding at the old lighthouse DSC04207.ARW',
      'שלום עולם תמונות מהחתונה 0042.JPG',
    ]) {
      for (final width in [90.0, 130.0, 170.0]) {
        final shown = await shownOf(tester, name, width);
        expect(shown, contains('…'));
        // As many characters as this, with the ellipsis among them, and then
        // one more.
        final kept = shown.characters.length;
        final longer = '${name.characters.take(kept ~/ 3)}…'
            '${name.characters.takeLast(kept - kept ~/ 3)}';
        final painter = TextPainter(
          text: TextSpan(text: longer, style: DataText.medium),
          textDirection: TextDirection.ltr,
        )..layout();
        expect(painter.width, greaterThan(width), reason: '$shown in $width');
        painter.dispose();
      }
    }
  });

  testWidgets('still has the whole text to offer', (tester) async {
    const name = '2024-09-12 Wedding at the old lighthouse DSC04207.ARW';
    await shownOf(tester, name, 160);
    expect(find.byTooltip(name), findsOneWidget);
    // Read out once, not a second time as the tooltip.
    expect(
      tester.getSemantics(find.bySemanticsLabel(name)),
      isSemantics(label: name, tooltip: ''),
    );
  });

  testWidgets('does not break up characters', (tester) async {
    const name = '👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦';
    final shown = await shownOf(tester, name, 80);
    expect(shown.replaceAll('👩‍👩‍👧‍👦', ''), '…');
  });
}
