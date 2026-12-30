import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/export_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/ui/sort/sort_screen.dart';

import 'sort_support.dart';

/// An export that goes on until the test ends it.
class _FakeExport extends ExportController {
  bool stopped = false;

  void show(ExportUiState next) => state = next;

  @override
  void cancel() => stopped = true;
}

void main() {
  setUpAll(loadAppFonts);

  const channel = MethodChannel('window_manager');

  /// What the app asked of its window.
  late List<String> window;

  /// Whether the app asked Android to leave it.
  late bool isLeft;

  setUp(() {
    window = [];
    isLeft = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      window.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') isLeft = true;
      return null;
    });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(channel, null)
        ..setMockMethodCallHandler(SystemChannels.platform, null);
    });
  });

  bool isClosed() => window.contains('destroy');

  /// Lets a dialog come or go. Work under way has things moving all the time.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  Future<void> clickClose(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('onEvent', {'eventName': 'close'}),
      ),
      (_) {},
    );
    await settle(tester);
  }

  testWidgets('the window closes at once when nothing is going on',
      (tester) async {
    await pumpApp(tester, sort: situations['moved']);
    // Without this, the system would close it without asking.
    expect(window, ['setPreventClose']);
    expect(
      await tester.binding.handleRequestAppExit(),
      AppExitResponse.exit,
    );
    await clickClose(tester);
    expect(isClosed(), isTrue);
  });

  final copying = SortUiState(
    phase: SortPhase.sorting,
    inputPath: shoot,
    outputPath: backup,
    progress: situations['sorting']!.progress,
  );
  final works = <String, ({SortUiState sort, String question, String no})>{
    'moving': (
      sort: situations['sorting']!,
      question: 'Stop moving photos and close?',
      no: 'Keep moving',
    ),
    'copying': (
      sort: copying,
      question: 'Stop copying photos and close?',
      no: 'Keep copying',
    ),
    'exporting': (
      sort: situations['moved']!,
      question: 'Stop exporting and close?',
      no: 'Keep exporting',
    ),
  };

  for (final MapEntry(key: name, value: work) in works.entries) {
    final exports = name == 'exporting';

    Future<ProviderContainer> begin(WidgetTester tester) async {
      final container = await pumpApp(
        tester,
        sort: work.sort,
        overrides: [exportControllerProvider.overrideWith(_FakeExport.new)],
      );
      if (exports) {
        (container.read(exportControllerProvider.notifier) as _FakeExport)
            .show(const ExportUiState(phase: ExportPhase.running));
      }
      return container;
    }

    bool isStopping(ProviderContainer container) => exports
        ? (container.read(exportControllerProvider.notifier) as _FakeExport)
            .stopped
        : fakeSortOf(container).asked.contains('cancel');

    void end(ProviderContainer container) {
      if (exports) {
        (container.read(exportControllerProvider.notifier) as _FakeExport)
            .show(const ExportUiState(phase: ExportPhase.done));
      } else {
        fakeSortOf(container).show(situations['stopped']!);
      }
    }

    testWidgets('$name goes on unless the person stops it', (tester) async {
      final container = await begin(tester);
      await clickClose(tester);
      expect(find.text(work.question), findsOneWidget);
      // One question is enough.
      await clickClose(tester);
      expect(find.text(work.question), findsOneWidget);
      await tap(tester, work.no);
      expect(find.text(work.question), findsNothing);
      expect(isStopping(container), isFalse);
      expect(isClosed(), isFalse);

      // The photo on its way comes to a good end first.
      await clickClose(tester);
      await tap(tester, 'Stop and close');
      expect(isStopping(container), isTrue);
      expect(find.text('Stopping after this photo'), findsOneWidget);
      expect(isClosed(), isFalse);
      end(container);
      await settle(tester);
      expect(isClosed(), isTrue);
    });

    testWidgets('$name that is over by itself leaves its report to be read',
        (tester) async {
      final container = await begin(tester);
      await clickClose(tester);
      end(container);
      await settle(tester);
      expect(find.text(work.question), findsNothing);
      expect(isClosed(), isFalse);
    });
  }

  testWidgets('quitting from a menu waits for the same answer', (tester) async {
    final container = await pumpApp(tester, sort: situations['sorting']);
    var answer = tester.binding.handleRequestAppExit();
    await settle(tester);
    await tap(tester, 'Keep moving');
    expect(await answer, AppExitResponse.cancel);

    answer = tester.binding.handleRequestAppExit();
    await settle(tester);
    await tap(tester, 'Stop and close');
    fakeSortOf(container).show(situations['stopped']!);
    await settle(tester);
    expect(await answer, AppExitResponse.exit);
    // On a Mac, closing the window comes back here.
    expect(
      await tester.binding.handleRequestAppExit(),
      AppExitResponse.exit,
    );
  });

  testWidgets('nobody has to wait for a drive that does not answer',
      (tester) async {
    await pumpApp(tester, sort: copying);
    await clickClose(tester);
    await tap(tester, 'Stop and close');
    // Any other photo is finished long before.
    final closeNow = find.text('Close now').hitTestable();
    final text = tester.getRect(find.text('Stopping after this photo'));
    await tester.pump(const Duration(seconds: 3));
    expect(closeNow, findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(closeNow, findsOneWidget);
    expect(tester.getRect(find.text('Stopping after this photo')), text);
    await tap(tester, 'Close now');
    expect(isClosed(), isTrue);
  });

  testWidgets('a double click on "Stop and close" does not cut the photo short',
      (tester) async {
    final container = await pumpApp(tester, sort: situations['sorting']);
    await clickClose(tester);
    // On the last letters. That is where "Close now" is later on.
    final label = tester.getRect(find.text('Stop and close'));
    final at = label.centerRight - const Offset(8, 0);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(at);
    await settle(tester);
    expect(find.text('Stopping after this photo'), findsOneWidget);
    expect(isClosed(), isFalse);
    fakeSortOf(container).show(situations['stopped']!);
    await settle(tester);
    expect(isClosed(), isTrue);
  });

  group('work that ends right after the question was answered', () {
    // The question is still fading at that moment.
    final answers = <String, Future<void> Function(WidgetTester)>{
      'with its button': (tester) => tester.tap(find.text('Keep moving')),
      'with Esc': (tester) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      'with a click beside it': (tester) => tester.tapAt(const Offset(5, 5)),
    };
    for (final MapEntry(key: how, value: answer) in answers.entries) {
      testWidgets('leaves the app where it is, $how', (tester) async {
        final container = await pumpApp(tester, sort: situations['sorting']);
        await clickClose(tester);
        await settle(tester);
        await answer(tester);
        await tester.pump(const Duration(milliseconds: 50));
        fakeSortOf(container).show(situations['moved']!);
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        // A screen that is leaving can still be seen, but not used.
        expect(find.byType(SortScreen).hitTestable(), findsOneWidget);
        expect(isClosed(), isFalse);
      });
    }

    testWidgets('leaves the list of what an export could not copy',
        (tester) async {
      final folder = Directory.systemTemp.createTempSync('exported_');
      addTearDown(() => folder.deleteSync(recursive: true));
      File(p.join(folder.path, 'IMG_1.JPG')).createSync();
      File(p.join(folder.path, cullSessionFileName))
          .writeAsStringSync('{"IMG_1":"keep"}');
      final container = await pumpApp(
        tester,
        overrides: [exportControllerProvider.overrideWith(_FakeExport.new)],
      );
      container.read(shellTabProvider.notifier).show(ShellTab.review);
      await tester.runAsync(
        () => container
            .read(cullControllerProvider.notifier)
            .openFolder(folder.path),
      );
      await settle(tester);
      await tester.tap(find.textContaining('Export '));
      await settle(tester);
      final export =
          container.read(exportControllerProvider.notifier) as _FakeExport;
      export.show(const ExportUiState(phase: ExportPhase.running));
      await clickClose(tester);

      await tester.tap(find.text('Keep exporting'));
      await tester.pump(const Duration(milliseconds: 50));
      export.show(
        ExportUiState(
          phase: ExportPhase.done,
          result: ExportResult(
            copied: 0,
            outputPath: '/photos/Selects',
            failures: [
              FileFailure(
                path: p.join(folder.path, 'IMG_1.JPG'),
                reason: 'The disk is full',
              ),
            ],
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Not everything was copied'), findsOneWidget);
    });
  });

  testWidgets('files that are being put back are waited for', (tester) async {
    final container = await pumpApp(tester, sort: situations['taking it back']);
    const waiting = 'Files are being put back';
    await clickClose(tester);
    expect(find.text(waiting), findsOneWidget);
    expect(find.text('Stop and close'), findsNothing);
    await tap(tester, 'Stay here');
    expect(find.text(waiting), findsNothing);

    // What could not be put back has to be seen.
    await clickClose(tester);
    fakeSortOf(container).show(situations['partly taken back']!);
    await settle(tester);
    expect(find.text(waiting), findsNothing);
    expect(isClosed(), isFalse);

    fakeSortOf(container).show(situations['taking it back']!);
    await clickClose(tester);
    expect(isClosed(), isFalse);
    fakeSortOf(container).show(situations['taken back']!);
    await settle(tester);
    expect(isClosed(), isTrue);
  });

  /// Shows the app with a decision that can't be saved in a folder [name].
  Future<ProviderContainer> pumpUnsaved(
    WidgetTester tester, {
    String name = 'Iceland',
    Size size = const Size(1100, 760),
  }) async {
    final parent = Directory.systemTemp.createTempSync('unsaved_');
    addTearDown(() => parent.deleteSync(recursive: true));
    final folder = Directory(p.join(parent.path, name))..createSync();
    File(p.join(folder.path, 'IMG_1.JPG')).createSync();
    final session = p.join(folder.path, cullSessionFileName);
    final container =
        await pumpApp(tester, size: size, sort: const SortUiState());
    await tester.runAsync(() async {
      final cull = container.read(cullControllerProvider.notifier);
      await cull.openFolder(folder.path);
      Directory(session).createSync();
      await cull.setFlagAt(0, CullFlag.keep);
    });
    await tester.pump();
    return container;
  }

  final giveUp = find.text('Give up your latest decisions?');
  bool isAskedToGiveUp() => giveUp.evaluate().isNotEmpty;

  testWidgets('decisions that can’t be saved are not lost without asking',
      (tester) async {
    await pumpUnsaved(tester);
    await clickClose(tester);
    await waitFor(tester, isAskedToGiveUp);
    await tap(tester, 'Stay here');
    await waitFor(tester, () => !isAskedToGiveUp());
    expect(isClosed(), isFalse);

    await clickClose(tester);
    await waitFor(tester, isAskedToGiveUp);
    await tap(tester, 'Give them up');
    await waitFor(tester, isClosed);
  });

  testWidgets('the window waits for decisions that are still being saved',
      (tester) async {
    final folder = Directory.systemTemp.createTempSync('unsaved_');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final name in ['IMG_1.JPG', 'IMG_2.JPG']) {
      File(p.join(folder.path, name)).createSync();
    }
    final session = p.join(folder.path, cullSessionFileName);
    final container = await pumpApp(tester, sort: const SortUiState());
    final cull = container.read(cullControllerProvider.notifier);
    await tester.runAsync(() async {
      await cull.openFolder(folder.path);
      // This one could not be saved at first.
      final obstacle = Directory(session)..createSync();
      await cull.setFlagAt(0, CullFlag.keep);
      obstacle.deleteSync();
    });
    unawaited(cull.setFlagAt(1, CullFlag.skip));
    await clickClose(tester);
    expect(isClosed(), isFalse);
    await waitFor(tester, isClosed);
    expect(
      File(session).readAsStringSync(),
      '{"IMG_1":"keep","IMG_2":"skip"}',
    );
  });

  for (final (size, textScale) in [
    (const Size(320, 568), 1.3),
    (const Size(568, 320), 2.0),
  ]) {
    testWidgets(
        'nothing is cut off at ${size.width.toInt()} px, text x$textScale',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      void expectWhole(String button) {
        for (final element in find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(RichText),
            )
            .evaluate()) {
          final text = element.renderObject! as RenderParagraph;
          expect(
            text.size.height,
            greaterThanOrEqualTo(text.getMinIntrinsicHeight(text.size.width)),
            reason: text.text.toPlainText(),
          );
        }
        expect(find.text(button).hitTestable(), findsOneWidget);
      }

      final container = await pumpUnsaved(
        tester,
        name: ('Wedding of Alexandra and Maximilian ' * 6).trim(),
        size: size,
      );
      await clickClose(tester);
      await waitFor(tester, isAskedToGiveUp);
      await settle(tester);
      expectWhole('Give them up');
      await tap(tester, 'Stay here');

      fakeSortOf(container).show(situations['taking it back']!);
      await clickClose(tester);
      expectWhole('Stay here');
      await tap(tester, 'Stay here');

      fakeSortOf(container).show(copying);
      await clickClose(tester);
      expectWhole('Stop and close');
      expectWhole('Keep copying');
      await tap(tester, 'Stop and close');
      await tester.pump(const Duration(seconds: 4));
      expectWhole('Close now');
    });
  }

  group('back on a phone', () {
    Future<void> goBack(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await settle(tester);
    }

    testWidgets('leaves at once when that costs nothing', (tester) async {
      await pumpApp(tester, sort: situations['moved']);
      await goBack(tester);
      expect(isLeft, isTrue);
    });

    testWidgets('asks before it cuts work short, and waits for the photo',
        (tester) async {
      final container = await pumpApp(tester, sort: situations['sorting']);
      final question = find.text('Stop moving photos and close?');
      await goBack(tester);
      expect(question, findsOneWidget);
      await tap(tester, 'Keep moving');
      expect(question, findsNothing);
      expect(fakeSortOf(container).asked, isEmpty);

      await goBack(tester);
      await tap(tester, 'Stop and close');
      expect(fakeSortOf(container).asked, ['cancel']);
      expect(isLeft, isFalse);
      fakeSortOf(container).show(situations['stopped']!);
      await settle(tester);
      expect(isLeft, isTrue);
    });

    testWidgets('waits for files that are being put back', (tester) async {
      final container =
          await pumpApp(tester, sort: situations['taking it back']);
      await goBack(tester);
      expect(find.text('Files are being put back'), findsOneWidget);
      expect(find.text('Stop and close'), findsNothing);
      expect(isLeft, isFalse);
      fakeSortOf(container).show(situations['taken back']!);
      await settle(tester);
      expect(isLeft, isTrue);
    });

    testWidgets('only goes from Review to Sort, whatever is going on',
        (tester) async {
      final container = await pumpApp(tester, sort: situations['sorting']);
      container.read(shellTabProvider.notifier).show(ShellTab.review);
      await tester.pump();
      await goBack(tester);
      expect(container.read(shellTabProvider), ShellTab.sort);
      expect(find.byType(AlertDialog), findsNothing);
      expect(isLeft, isFalse);
    });

    testWidgets('asks before decisions are given up', (tester) async {
      await pumpUnsaved(tester);
      await goBack(tester);
      await waitFor(tester, isAskedToGiveUp);
      expect(isLeft, isFalse);
      await tap(tester, 'Give them up');
      await waitFor(tester, () => isLeft);
    });
  });
}
