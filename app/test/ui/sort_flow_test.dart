import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/ui/theme.dart';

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
    // Nobody presses the next button any sooner, not on purpose.
    await tester.pump(doubleClickTime);
  }

  bool isCounted(SortUiState state) => state.plan != null && !state.planning;
  bool isOver(SortUiState state) => state.phase == SortPhase.done;

  testWidgets('a folder is sorted in place and handed over to Review',
      (tester) async {
    final shoot = makeShoot();
    final untouched = filesIn(shoot);
    final container = await pumpApp(tester, folders: [shoot.path]);

    await tap(tester, container, 'Choose folder', isCounted);
    expect(find.text('3 files will be moved'), findsOneWidget);
    expect(find.text('1 other file stays here'), findsOneWidget);
    expect(filesIn(shoot), untouched);

    await tap(tester, container, 'Move 3 files', isOver);
    expect(find.text('3 files moved'), findsOneWidget);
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

  testWidgets('decisions that can’t be saved are not lost on the way to Review',
      (tester) async {
    final shoot = makeShoot();
    final reviewed = makeShoot();
    final container = await pumpApp(tester, folders: [shoot.path]);
    await tester.runAsync(() async {
      final cull = container.read(cullControllerProvider.notifier);
      await cull.openFolder(reviewed.path);
      Directory(p.join(reviewed.path, 'cull_session.json')).createSync();
      await cull.setFlagAt(0, CullFlag.keep);
    });
    await tap(tester, container, 'Choose folder', isCounted);
    await tap(tester, container, 'Move 3 files', isOver);

    ShellTab inFront() => container.read(shellTabProvider);
    CullState review() => container.read(cullControllerProvider);
    final question = find.text('Give up your latest decisions?');
    Future<void> beAsked() async {
      await tester.tap(find.text('Review these photos'));
      await waitFor(tester, () => question.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    }

    await beAsked();
    await tester.tap(find.text('Stay here'));
    await tester.pumpAndSettle();
    expect(inFront(), ShellTab.sort);
    expect(review().dir!.path, reviewed.path);

    await beAsked();
    await tester.tap(find.text('Give them up'));
    await waitFor(tester, () => review().dir!.path == shoot.path);
    expect(inFront(), ShellTab.review);

    // From there and back again, Review stays at its photo.
    container.read(cullControllerProvider.notifier).goto(1);
    container.read(shellTabProvider.notifier).show(ShellTab.sort);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review these photos'));
    await waitFor(tester, () => inFront() == ShellTab.review);
    expect(review().loading, isFalse);
    expect(review().index, 1);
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
    expect(find.text('3 files will be copied'), findsOneWidget);
    expect(filesIn(backup), isEmpty);

    await tap(tester, container, 'Copy 3 files', isOver);
    expect(find.text('3 files copied'), findsOneWidget);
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
    expect(find.text('Move 3 files'), findsOneWidget);
    await tap(tester, container, 'Change', isCounted);
    expect(find.text('Move 3 files'), findsOneWidget);
  });
}
