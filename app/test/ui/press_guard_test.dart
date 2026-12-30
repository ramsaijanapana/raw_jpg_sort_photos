import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/ui/widgets/press_guard.dart';

void main() {
  /// How often the button was pressed, by what it was for at the time.
  late List<String> presses;
  late WidgetStatesController states;

  setUp(() {
    presses = [];
    states = WidgetStatesController();
    addTearDown(states.dispose);
  });

  /// Shows a button that does [purpose].
  Future<void> show(WidgetTester tester, String purpose) => tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: PressGuard(
              purpose: purpose,
              child: FilledButton(
                autofocus: true,
                statesController: states,
                onPressed: () => presses.add(purpose),
                child: const Text('Press'),
              ),
            ),
          ),
        ),
      );

  final button = find.byType(FilledButton);

  testWidgets('what has just taken the place of another takes no press',
      (tester) async {
    await show(tester, 'move');
    await tester.tap(button);
    expect(presses, ['move']);

    await show(tester, 'stop');
    for (var i = 0; i < 5; i++) {
      await tester.tap(button);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(presses, ['move']);

    await tester.tap(button);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(presses, ['move', 'stop', 'stop']);
  });

  testWidgets('it takes presses again half a second after the last change',
      (tester) async {
    await show(tester, 'move');
    await show(tester, 'stop');
    await tester.pump(const Duration(milliseconds: 400));
    await show(tester, 'undo');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(button);
    expect(presses, isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(button);
    expect(presses, ['undo']);
  });

  testWidgets('a press does not count when what it is for changes halfway',
      (tester) async {
    await show(tester, 'try again');
    final press = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 80));
    await show(tester, 'move');
    await tester.pump(const Duration(milliseconds: 600));
    await press.up();
    expect(presses, isEmpty);

    await tester.tap(button);
    expect(presses, ['move']);
  });

  testWidgets('a key that is held down counts once', (tester) async {
    await show(tester, 'move');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 30));
      if (i == 10) await show(tester, 'stop');
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(presses, ['move']);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, ['move', 'stop']);
  });

  testWidgets('nothing about it can be seen', (tester) async {
    await show(tester, 'move');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(button));
    await tester.pump();
    expect(states.value, contains(WidgetState.hovered));
    final before = {...states.value};

    await show(tester, 'stop');
    for (var i = 0; i < 7; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(states.value, before);
    }
    expect(tester.widget<FilledButton>(button).enabled, isTrue);
  });
}
