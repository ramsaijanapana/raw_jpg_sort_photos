import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/export_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';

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

  setUp(() {
    window = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      window.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
    await tap(tester, 'Close now');
    expect(isClosed(), isTrue);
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

  testWidgets('decisions that can’t be saved are not lost without asking',
      (tester) async {
    final folder = Directory.systemTemp.createTempSync('unsaved_');
    addTearDown(() => folder.deleteSync(recursive: true));
    File(p.join(folder.path, 'IMG_1.JPG')).createSync();
    final session = p.join(folder.path, cullSessionFileName);
    final container = await pumpApp(tester, sort: const SortUiState());
    await tester.runAsync(() async {
      final cull = container.read(cullControllerProvider.notifier);
      await cull.openFolder(folder.path);
      Directory(session).createSync();
      await cull.setFlagAt(0, CullFlag.keep);
    });

    final question = find.text('Give up your latest decisions?');
    bool isAsked() => question.evaluate().isNotEmpty;

    await clickClose(tester);
    await waitFor(tester, isAsked);
    await tap(tester, 'Stay here');
    await waitFor(tester, () => !isAsked());
    expect(isClosed(), isFalse);

    await clickClose(tester);
    await waitFor(tester, isAsked);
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
}
