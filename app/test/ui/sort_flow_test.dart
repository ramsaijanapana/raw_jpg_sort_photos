import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';

import 'sort_support.dart';

/// The way through the app with real files. Only the system's window for
/// choosing a folder is stood in for.
void main() {
  setUpAll(loadAppFonts);

  /// Three photos, one of them only as RAW, and a file that is none.
  Directory makeShoot() {
    final folder = Directory.systemTemp.createTempSync('shoot_');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final name in ['IMG_1.ARW', 'IMG_1.JPG', 'IMG_2.ARW', 'notes.txt']) {
      File(p.join(folder.path, name)).writeAsStringSync(name);
    }
    return folder;
  }

  List<String> filesIn(Directory folder) => [
        for (final entity in folder.listSync(recursive: true))
          if (entity is File) p.relative(entity.path, from: folder.path),
      ]..sort();

  /// Taps [button] and lets the real file work behind it run until [isDone].
  Future<void> tap(
    WidgetTester tester,
    ProviderContainer container,
    String button,
    bool Function(SortUiState state) isDone,
  ) async {
    await tester.runAsync(() async {
      await tester.tap(find.text(button));
      final patience = Stopwatch()..start();
      while (!isDone(container.read(sortControllerProvider)) &&
          patience.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
  }

  bool isCounted(SortUiState state) => state.plan != null;
  bool isOver(SortUiState state) => state.phase == SortPhase.done;

  testWidgets('a folder is sorted in place and handed over to Review',
      (tester) async {
    final shoot = makeShoot();
    final untouched = filesIn(shoot);
    final container = await pumpApp(tester, folders: [shoot.path]);

    await tap(tester, container, 'Choose folder', isCounted);
    expect(find.text('3 photos will be moved'), findsOneWidget);
    expect(find.text('1 other file stays here'), findsOneWidget);
    expect(filesIn(shoot), untouched);

    await tap(tester, container, 'Move 3 photos', isOver);
    expect(find.text('3 photos moved'), findsOneWidget);
    expect(filesIn(shoot), [
      'JPG/IMG_1.JPG',
      'RAW/IMG_1.ARW',
      'RAW/IMG_2.ARW',
      'notes.txt',
    ]);

    await tester.runAsync(() async {
      await tester.tap(find.text('Review these photos'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(shellTabProvider), ShellTab.review);
    expect(container.read(cullControllerProvider).pairs, hasLength(2));

    // The keyboard is in the right place without another click.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(cullControllerProvider).keptCount, 1);
  });

  testWidgets('photos copied to another folder stay where they were too',
      (tester) async {
    final shoot = makeShoot();
    final untouched = filesIn(shoot);
    final backup = Directory.systemTemp.createTempSync('backup_');
    addTearDown(() => backup.deleteSync(recursive: true));
    final container =
        await pumpApp(tester, folders: [shoot.path, backup.path]);

    await tap(tester, container, 'Choose folder', isCounted);
    await tap(
      tester,
      container,
      'In another folder',
      (state) => state.outputPath != null && isCounted(state),
    );
    expect(find.text('3 photos will be copied'), findsOneWidget);
    expect(filesIn(backup), isEmpty);

    await tap(tester, container, 'Copy 3 photos', isOver);
    expect(find.text('3 photos copied'), findsOneWidget);
    expect(
      find.text('The originals in “${p.basename(shoot.path)}” were left alone.'),
      findsOneWidget,
    );
    expect(find.text('1 other file was not copied.'), findsOneWidget);
    expect(filesIn(shoot), untouched);
    expect(
      filesIn(backup),
      ['JPG/IMG_1.JPG', 'RAW/IMG_1.ARW', 'RAW/IMG_2.ARW'],
    );
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('closing the folder window changes nothing', (tester) async {
    final shoot = makeShoot();
    final container = await pumpApp(tester, folders: [shoot.path]);
    await tap(tester, container, 'Choose folder', isCounted);
    await tap(tester, container, 'In another folder', isCounted);
    expect(find.text('Move 3 photos'), findsOneWidget);
    await tap(tester, container, 'Change', isCounted);
    expect(find.text('Move 3 photos'), findsOneWidget);
  });
}
