import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/services/stay_awake.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/export_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';

import '../state/state_support.dart';
import '../ui/sort_support.dart' show fakeSortOf, pumpApp;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  /// What the system was told: true to stay awake, false that it need not.
  late List<Object?> told;

  /// Plays the native side. Without this it is missing.
  void native(Future<void> Function() answer) =>
      messenger.setMockMethodCallHandler(stayAwakeChannel, (call) {
        told.add(call.arguments);
        return answer();
      });

  setUp(() {
    told = [];
    native(() async {});
    addTearDown(
      () => messenger.setMockMethodCallHandler(stayAwakeChannel, null),
    );
  });

  group('The system stays awake', () {
    late ProviderContainer app;
    late Directory shoot;

    SortController sort() => app.read(sortControllerProvider.notifier);
    SortPhase sorted() => app.read(sortControllerProvider).phase;

    Future<void> export(Directory destination) =>
        app.read(exportControllerProvider.notifier).run(
              folder: shoot.path,
              destination: destination.path,
              includeJpgs: true,
              includeSidecars: true,
            );
    ExportPhase exported() => app.read(exportControllerProvider).phase;

    /// Expects it to do so for as long as [work] takes, and no longer.
    Future<void> during(Future<void> Function() work) async {
      told.clear();
      final done = work();
      await app.pump();
      expect(told, [true]);
      await done;
      await app.pump();
      expect(told, [true, false]);
    }

    setUp(() async {
      app = await startApp();
      app.listen(stayAwakeProvider, (_, _) {});
      shoot = tempFolder();
      for (var i = 1; i <= 3; i++) {
        put(shoot, 'IMG_$i.ARW');
        put(shoot, 'IMG_$i.JPG');
      }
      put(shoot, 'cull_session.json', '{"IMG_1":"keep"}');
      await sort().setInput(shoot.path);
      await app.read(cullControllerProvider.notifier).openFolder(shoot.path);
      await until(() => !app.read(sortControllerProvider).planning);
      expect(told, isEmpty);
    });

    test('while photos are sorted, and again while they are put back',
        () async {
      await during(sort().start);
      expect(sorted(), SortPhase.done);
      await during(sort().undo);
      expect(sorted(), SortPhase.undone);
    });

    test('while photos are exported', () async {
      await during(() => export(tempFolder()));
      expect(exported(), ExportPhase.done);
    });

    test('until a sort and an export at the same time are both done', () async {
      final other = tempFolder();
      put(other, 'IMG_9.ARW');
      await sort().setInput(other.path);
      await during(
        () => Future.wait([sort().start(), export(tempFolder())]),
      );
      expect(sorted(), SortPhase.done);
      expect(exported(), ExportPhase.done);
    });

    test('no longer than until an error', () async {
      final file = put(tempFolder(), 'a file');
      await during(() => export(Directory(p.join(file.path, 'Selects'))));
      expect(exported(), ExportPhase.error);

      shoot.deleteSync(recursive: true);
      await during(sort().start);
      expect(sorted(), SortPhase.error);
    });

    test('if it can, and photos are sorted all the same', () async {
      native(() => throw PlatformException(code: 'no'));
      await during(sort().start);
      expect(sorted(), SortPhase.done);

      told.clear();
      messenger.setMockMethodCallHandler(stayAwakeChannel, null);
      await sort().undo();
      await pumpEventQueue();
      expect(told, isEmpty);
      expect(sorted(), SortPhase.undone);
    });
  });

  testWidgets('The app sees to it, whichever screen is in front',
      (tester) async {
    final app = await pumpApp(tester, sort: const SortUiState());
    fakeSortOf(app).show(const SortUiState(phase: SortPhase.sorting));
    await tester.pump();
    expect(told, [true]);

    app.read(shellTabProvider.notifier).show(ShellTab.review);
    await tester.pump();
    fakeSortOf(app).show(const SortUiState());
    await tester.pump();
    expect(told, [true, false]);
  });

  test('Every system that has an answer listens for the question', () {
    const files = [
      'android/app/src/main/kotlin/com/photosorter/photo_sorter/'
          'MainActivity.kt',
      'ios/Runner/AppDelegate.swift',
      'macos/Runner/MainFlutterWindow.swift',
      'windows/runner/flutter_window.cpp',
    ];
    for (final path in files) {
      expect(
        File(path).readAsStringSync(),
        contains('"${stayAwakeChannel.name}"'),
        reason: path,
      );
    }
  });
}
