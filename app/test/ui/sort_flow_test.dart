import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/services/folder_access_service.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/ui/theme.dart';

import 'sort_support.dart';

/// Folders on drives that take their time.
class _SlowAccess extends FolderAccessService {
  _SlowAccess(super.prefs);

  /// By their path, what the folders wait for before they can be read.
  final waiting = <String, Completer<void>>{};

  @override
  Future<void> restore(String path) async => waiting[path]?.future;
}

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

  group('“Review these photos” while Review is busy', () {
    late Directory shoot;
    late Directory other;
    late _SlowAccess access;
    late ProviderContainer container;

    CullState review() => container.read(cullControllerProvider);
    CullController cull() => container.read(cullControllerProvider.notifier);

    /// Sorts a folder that is open in Review, where the second photo is on the
    /// screen after a decision about the first. [meanwhile] happens before the
    /// sort is over.
    Future<void> sort(WidgetTester tester, void Function() meanwhile) async {
      shoot = makeShoot();
      other = makeShoot();
      container = await pumpApp(
        tester,
        folders: [shoot.path],
        access: (prefs) => access = _SlowAccess(prefs),
      );
      await tap(tester, container, 'Choose folder', isCounted);
      await tester.runAsync(() async {
        await cull().openFolder(shoot.path);
        cull().keep();
        await Future<void>.delayed(advanceDelay * 2);
      });
      expect(review().index, 1);
      meanwhile();
      await tap(tester, container, 'Move 3 files', isOver);
    }

    /// Lets what waits for [folder] go on.
    Future<void> answer(WidgetTester tester, Directory folder) async {
      access.waiting.remove(folder.path)!.complete();
      await waitFor(tester, () => !review().loading);
      await tester.pump();
    }

    void expectTheSortedPhotos() {
      expect(container.read(shellTabProvider), ShellTab.review);
      expect(review().dir!.path, shoot.path);
      expect(review().loading, isFalse);
      expect(
        p.split(review().currentPair!.primary.path),
        contains(anyOf('RAW', 'JPG')),
      );
    }

    testWidgets('leaves it to catch up with the sort', (tester) async {
      await sort(
        tester,
        () => access.waiting[shoot.path] = Completer(),
      );
      await waitFor(tester, () => review().loading);
      await tester.tap(find.text('Review these photos'));
      expect(container.read(shellTabProvider), ShellTab.review);
      await tester.pump(const Duration(milliseconds: 100));
      await answer(tester, shoot);
      expectTheSortedPhotos();
      // Reading the folder anew would have lost where the photos went.
      expect(review().index, 1);
      expect(review().canUndo, isTrue);
      expect(review().keptCount, 1);
    });

    testWidgets('comes before a folder that Review is still reading',
        (tester) async {
      await sort(tester, () {});
      access.waiting[other.path] = Completer();
      unawaited(cull().openFolder(other.path));
      await tester.pump();
      expect(review().loading, isTrue);

      await tester.tap(find.text('Review these photos'));
      await waitFor(tester, () => !review().loading);
      expectTheSortedPhotos();
      await answer(tester, other);
      expectTheSortedPhotos();
    });

    testWidgets('waits no longer for that one than for any drive',
        (tester) async {
      await sort(tester, () {
        access.waiting[other.path] = Completer();
        unawaited(cull().openFolder(other.path));
      });
      expect(review().loading, isTrue);
      await tester.tap(find.text('Review these photos'));
      await tester.pump(const Duration(seconds: 3));
      await waitFor(tester, () => !review().loading);
      expectTheSortedPhotos();
      await answer(tester, other);
      expectTheSortedPhotos();
    });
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
