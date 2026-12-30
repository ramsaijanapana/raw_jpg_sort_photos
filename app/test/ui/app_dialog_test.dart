import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/ui/widgets/app_dialog.dart';

void main() {
  /// Opens a dialog with a click beside where it appears.
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Align(
            alignment: Alignment.topLeft,
            child: TextButton(
              onPressed: () => showAppDialog<void>(
                context,
                (context) => AlertDialog(
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
  }

  final dialog = find.byType(AlertDialog);
  const beside = Offset(20, 20);

  final waysOut = <String, Future<void> Function(WidgetTester)>{
    'a click beside it': (tester) => tester.tapAt(beside),
    'Esc': (tester) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
    'back': (tester) => tester.binding.handlePopRoute(),
  };
  for (final MapEntry(key: how, value: leave) in waysOut.entries) {
    testWidgets('does not close with $how until a double click is over',
        (tester) async {
      await open(tester);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 120));
        await leave(tester);
      }
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);

      await leave(tester);
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
    });
  }

  testWidgets('closes with its button at any time', (tester) async {
    await open(tester);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });
}
