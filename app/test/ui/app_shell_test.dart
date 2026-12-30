import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/services/prefs_service.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/export_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/ui/review/review_screen.dart';
import 'package:photo_sorter/ui/sort/sort_screen.dart';

import 'sort_support.dart';

class _EndlessExport extends ExportController {
  @override
  Future<void> run({
    required String folder,
    required String destination,
    required bool includeJpgs,
    required bool includeSidecars,
  }) async =>
      state = const ExportUiState(phase: ExportPhase.running);
}

void main() {
  setUpAll(loadAppFonts);

  ShellTab inFront(ProviderContainer container) =>
      container.read(shellTabProvider);

  /// Presses [key] together with Ctrl, or with Cmd.
  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey holding = LogicalKeyboardKey.controlLeft,
  }) async {
    await tester.sendKeyDownEvent(holding);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(holding);
    await tester.pump();
  }

  testWidgets('has a rail on a wide window and a bar on a phone',
      (tester) async {
    await pumpApp(tester, size: const Size(720, 600));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    resizeWindow(tester, const Size(719, 600));
    await tester.pump();
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('has the rail on a phone held sideways as well', (tester) async {
    await pumpApp(tester, size: const Size(667, 375));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    // Half the screen of an upright one is low, but has no width to spare.
    resizeWindow(tester, const Size(390, 420));
    await tester.pump();
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('goes to a screen by click, and by shortcut from either one',
      (tester) async {
    final container = await pumpApp(tester);
    await tester.tap(find.text('Review'));
    await tester.pump();
    expect(inFront(container), ShellTab.review);
    await tester.tap(find.text('Sort'));
    await tester.pump();
    expect(inFront(container), ShellTab.sort);

    for (var round = 0; round < 2; round++) {
      await press(tester, LogicalKeyboardKey.digit2);
      expect(inFront(container), ShellTab.review);
      await press(tester, LogicalKeyboardKey.digit1);
      expect(inFront(container), ShellTab.sort);
    }
  });

  testWidgets('the shortcuts are Cmd+1 and Cmd+2 on a Mac', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final container = await pumpApp(tester);
      await press(tester, LogicalKeyboardKey.digit2);
      expect(inFront(container), ShellTab.sort);
      await press(
        tester,
        LogicalKeyboardKey.digit2,
        holding: LogicalKeyboardKey.metaLeft,
      );
      expect(inFront(container), ShellTab.review);
      expect(find.byTooltip('Cmd+1'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('back goes from Review to Sort, and only then out of the app',
      (tester) async {
    final left = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') left.add(call.method);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final container = await pumpApp(tester, size: const Size(390, 844));
    container.read(shellTabProvider.notifier).show(ShellTab.review);
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(inFront(container), ShellTab.sort);
    expect(left, isEmpty);

    await tester.binding.handlePopRoute();
    expect(left, hasLength(1));
  });

  testWidgets('no key reaches Review while Sort is in front', (tester) async {
    final here = Directory.systemTemp.createTempSync('keys_');
    addTearDown(() => here.deleteSync(recursive: true));
    for (var i = 1; i <= 3; i++) {
      File(p.join(here.path, 'IMG_000$i.JPG')).writeAsBytesSync([i]);
    }
    final container = await pumpApp(tester);
    void show(ShellTab tab) =>
        container.read(shellTabProvider.notifier).show(tab);

    show(ShellTab.review);
    await tester.pump();
    await tester.runAsync(
      () => container.read(cullControllerProvider.notifier).openFolder(
            here.path,
          ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    // The keys do work there, or the rest would prove nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(cullControllerProvider).keptCount, 1);

    final waysBack = <String, Future<void> Function()>{
      'the rail': () => tester.tap(find.text('Sort')),
      'the shortcut': () => press(tester, LogicalKeyboardKey.digit1),
      'back': () async => await tester.binding.handlePopRoute(),
      'another part of the app': () async => show(ShellTab.sort),
    };
    for (final MapEntry(key: way, value: goBack) in waysBack.entries) {
      show(ShellTab.review);
      await tester.pump(const Duration(milliseconds: 100));
      await goBack();
      await tester.pump(const Duration(milliseconds: 100));
      expect(inFront(container), ShellTab.sort, reason: way);
      for (final key in [
        LogicalKeyboardKey.keyK,
        LogicalKeyboardKey.keyX,
        LogicalKeyboardKey.keyU,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowUp,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump(const Duration(milliseconds: 300));
      }
      final review = container.read(cullControllerProvider);
      expect(review.keptCount, 1, reason: way);
      expect(review.skipCount, 0, reason: way);
      expect(review.index, 1, reason: way);
    }
  });

  testWidgets('a dropped folder goes to the screen in front, and no other',
      (tester) async {
    final folders = [
      for (final name in ['first_', 'second_'])
        Directory.systemTemp.createTempSync(name),
    ];
    for (final folder in folders) {
      addTearDown(() => folder.deleteSync(recursive: true));
      File(p.join(folder.path, 'IMG_1.JPG')).createSync();
    }
    final [first, second] = [for (final folder in folders) folder.path];
    final container = await pumpApp(tester);
    (String?, String?) taken() => (
          container.read(sortControllerProvider).inputPath,
          container.read(cullControllerProvider).dir?.path,
        );

    await dropPath(tester, first, const Offset(600, 400));
    await waitFor(tester, () => taken().$1 != null);
    expect(taken(), (first, null));
    container.read(shellTabProvider.notifier).show(ShellTab.review);
    await tester.pump(const Duration(milliseconds: 300));
    await dropPath(tester, second, const Offset(600, 400));
    await waitFor(tester, () => taken().$2 != null);
    expect(taken(), (first, second));
  });

  group('whoever comes back to the window', () {
    void leaveAndReturn(WidgetTester tester) => tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    testWidgets('sees what is in the folder by now', (tester) async {
      final container =
          await pumpApp(tester, sort: situations['ready to move']);
      final asked = fakeSortOf(container).asked;
      leaveAndReturn(tester);
      expect(asked, ['refresh']);

      // Behind Review nobody sees it, but everyone does who goes there.
      container.read(shellTabProvider.notifier).show(ShellTab.review);
      await tester.pump();
      leaveAndReturn(tester);
      expect(asked, ['refresh']);
      container.read(shellTabProvider.notifier).show(ShellTab.sort);
      await tester.pump();
      expect(asked, ['refresh', 'refresh']);
    });

    testWidgets('sees no plan where there was none', (tester) async {
      final container = await pumpApp(tester, sort: const SortUiState());
      leaveAndReturn(tester);
      fakeSortOf(container).show(situations['unreadable']!);
      leaveAndReturn(tester);
      expect(fakeSortOf(container).asked, isEmpty);
    });

    testWidgets('has the decisions saved that could not be before',
        (tester) async {
      final folder = Directory.systemTemp.createTempSync('unsaved_');
      addTearDown(() => folder.deleteSync(recursive: true));
      File(p.join(folder.path, 'IMG_1.JPG')).createSync();
      final container = await pumpApp(tester);
      await tester.runAsync(() async {
        final cull = container.read(cullControllerProvider.notifier);
        await cull.openFolder(folder.path);
        final obstacle =
            Directory(p.join(folder.path, 'cull_session.json'))..createSync();
        await cull.setFlagAt(0, CullFlag.keep);
        obstacle.deleteSync();
      });
      bool isInDanger() => container.read(cullControllerProvider).saveFailed;
      expect(isInDanger(), isTrue);
      leaveAndReturn(tester);
      await waitFor(tester, () => !isInDanger());
    });

    testWidgets('finds the folders of a drive that was connected meanwhile',
        (tester) async {
      final drive = Directory.systemTemp.createTempSync('drive_');
      addTearDown(() => drive.deleteSync(recursive: true));
      final shoot = Directory(p.join(drive.path, 'Iceland'));
      final container = await pumpApp(tester);
      await container.read(prefsServiceProvider).setLastCullDir(shoot.path);
      container.read(shellTabProvider.notifier).show(ShellTab.review);
      await tester.pump();
      expect(find.text('Resume Iceland'), findsNothing);

      shoot.createSync();
      leaveAndReturn(tester);
      await tester.pump();
      expect(find.text('Resume Iceland'), findsOneWidget);
    });
  });

  testWidgets('nobody gets to Sort while kept photos are being exported',
      (tester) async {
    final folder = Directory.systemTemp.createTempSync('exported_');
    addTearDown(() => folder.deleteSync(recursive: true));
    File(p.join(folder.path, 'IMG_1.JPG')).createSync();
    File(p.join(folder.path, 'cull_session.json'))
        .writeAsStringSync('{"IMG_1":"keep"}');
    final container = await pumpApp(
      tester,
      folders: ['/photos/Selects'],
      overrides: [exportControllerProvider.overrideWith(_EndlessExport.new)],
    );
    container.read(shellTabProvider.notifier).show(ShellTab.review);
    await tester.runAsync(
      () => container
          .read(cullControllerProvider.notifier)
          .openFolder(folder.path),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.textContaining('Export '));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Choose a folder and export'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      container.read(exportControllerProvider).phase,
      ExportPhase.running,
    );

    // A sort could move the photos away before they are copied.
    await press(tester, LogicalKeyboardKey.digit1);
    await tester.tap(find.text('Sort'), warnIfMissed: false);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    expect(inFront(container), ShellTab.review);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('nothing moves on a hidden screen', (tester) async {
    final container =
        await pumpApp(tester, sort: situations['getting ready']);
    expect(tester.binding.hasScheduledFrame, isTrue);

    container.read(shellTabProvider.notifier).show(ShellTab.review);
    // The change of screens has an end. The bar of a sort that is getting
    // ready does not.
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('screens keep what they show when the layout changes',
      (tester) async {
    await pumpApp(tester, sort: situations['ready to move']);
    final before = tester.state(find.byType(SortScreen));
    final reviewBefore =
        tester.state(find.byType(ReviewScreen, skipOffstage: false));

    resizeWindow(tester, const Size(390, 844));
    await tester.pump();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.state(find.byType(SortScreen)), same(before));
    expect(
      tester.state(find.byType(ReviewScreen, skipOffstage: false)),
      same(reviewBefore),
    );
  });

  testWidgets('says which screen is in front', (tester) async {
    Tristate isSelected(String label) => tester
        .getSemantics(find.text(label))
        .getSemanticsData()
        .flagsCollection
        .isSelected;
    for (final size in const [Size(390, 844), Size(1100, 760)]) {
      final container = await pumpApp(tester, size: size);
      expect(isSelected('Sort'), Tristate.isTrue);
      expect(isSelected('Review'), Tristate.isFalse);
      container.read(shellTabProvider.notifier).show(ShellTab.review);
      await tester.pump();
      expect(isSelected('Sort'), Tristate.isFalse);
      expect(isSelected('Review'), Tristate.isTrue);
    }
  });
}
