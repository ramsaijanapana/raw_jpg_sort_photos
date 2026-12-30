import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/path_lock.dart';
import 'package:photo_sorter/services/prefs_service.dart';
import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/state/sort_runs.dart';

import 'state_support.dart';

void main() {
  late ProviderContainer app;
  late Directory shoot;

  setUp(() async {
    app = await startApp();
    shoot = tempFolder();
  });

  SortController sort() => app.read(sortControllerProvider.notifier);
  SortUiState now() => app.read(sortControllerProvider);
  PrefsService settings() => app.read(prefsServiceProvider);
  FakeFolderWindow folderWindow() => folderWindowOf(app);
  String name(Directory folder) => p.basename(folder.path);

  /// Pairs of a RAW and a JPG, called `IMG_1` and so on.
  void takePairs(int count) {
    for (var i = 1; i <= count; i++) {
      put(shoot, 'IMG_$i.ARW');
      put(shoot, 'IMG_$i.JPG');
    }
  }

  Future<void> counted() => until(() => !now().planning);

  Future<void> choose([Directory? folder]) async {
    await sort().setInput((folder ?? shoot).path);
    await counted();
  }

  Future<void> copyTo(String path) async {
    final picking = sort().pickOutput();
    folderWindow().choose(path);
    await picking;
    await counted();
  }

  /// Does [something] when the next sort is at its first photo.
  void atFirstPhoto(void Function() something) {
    late final ProviderSubscription<SortProgress?> waiting;
    waiting = app.listen(
      sortControllerProvider.select((sort) => sort.progress),
      (_, progress) {
        if (progress == null) return;
        waiting.close();
        something();
      },
    );
  }

  /// Every state from now on.
  List<SortUiState> watch() {
    final states = <SortUiState>[];
    app.listen(sortControllerProvider, (_, state) => states.add(state));
    return states;
  }

  group('Choosing', () {
    test('a folder is counted and remembered', () async {
      takePairs(2);
      put(shoot, 'notes.txt');
      final picking = sort().pickInput();
      folderWindow().choose(shoot.path);
      await picking;
      expect(now().plan, isNull);
      expect(now().planning, isTrue);
      await counted();
      expect(now().plan!.photoCount, 4);
      expect(now().plan!.otherCount, 1);
      expect(now().movesFiles, isTrue);
      expect(settings().lastSortInput, shoot.path);
    });

    test('the app starts with the folder sorted last, if it is there',
        () async {
      takePairs(1);
      app = await startApp(settings: {'lastSortInput': shoot.path});
      expect(now().inputPath, shoot.path);
      await counted();
      expect(now().plan!.photoCount, 2);

      app = await startApp(settings: {'lastSortInput': '${shoot.path}/gone'});
      expect(now().inputPath, isNull);
      expect(now().planning, isFalse);
    });

    test('options are remembered', () async {
      expect(now().includeSidecars, isTrue);
      expect(now().onConflict, ConflictPolicy.skip);
      sort()
        ..setIncludeSidecars(false)
        ..setOnConflict(ConflictPolicy.keepBoth);
      expect(settings().sortSidecars, isFalse);
      expect(settings().sortKeepBoth, isTrue);

      app = await startApp(
        settings: {'sortSidecars': false, 'sortKeepBoth': true},
      );
      expect(now().includeSidecars, isFalse);
      expect(now().onConflict, ConflictPolicy.keepBoth);
    });

    test('of two folders chosen in a row, the last one counts', () async {
      takePairs(1);
      final next = tempFolder();
      put(next, 'IMG_9.ARW');
      for (var i = 0; i < 300; i++) {
        put(shoot, 'more_$i.JPG');
      }
      await Future.wait([
        sort().setInput(shoot.path),
        sort().setInput(next.path),
      ]);
      await counted();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(now().inputPath, next.path);
      expect(now().plan!.photoCount, 1);
    });

    test('closing the folder window changes nothing', () async {
      takePairs(1);
      await choose();
      final before = now();
      for (final pick in [sort().pickInput, sort().pickOutput]) {
        final picking = pick();
        folderWindow().close();
        await picking;
        expect(now(), same(before));
      }
    });

    test('a folder that can’t be used is said to be, and leaves the last one',
        () async {
      takePairs(1);
      await choose();
      final plan = now().plan;
      Future<void> refuse(Future<void> Function() pick) async {
        final picking = pick();
        folderWindow().refuse('Not that one.');
        await picking;
        expect(now().notice, 'Not that one.');
        expect(now().phase, SortPhase.idle);
        expect(now().plan, same(plan));
      }

      await refuse(sort().pickInput);
      sort().dismissNotice();
      expect(now().notice, isNull);

      // It also goes with whatever the person does next.
      final actions = <String, void Function()>{
        'an option': () => sort().setIncludeSidecars(false),
        'another option': () => sort().setOnConflict(ConflictPolicy.keepBoth),
        'the destination': () => sort().clearOutput(),
        'another folder': () => sort().setInput(shoot.path),
        'the sort': () => sort().start(),
      };
      for (final MapEntry(key: action, value: act) in actions.entries) {
        final picking = sort().pickOutput();
        folderWindow().refuse('Not that one.');
        await picking;
        expect(now().notice, isNotNull);
        act();
        expect(now().notice, isNull, reason: action);
        await counted();
      }
    });

    test('a dropped folder is taken, a dropped file is not', () async {
      takePairs(1);
      await sort().dropInput(p.join(shoot.path, 'IMG_1.ARW'));
      expect(now().inputPath, isNull);
      expect(now().notice, contains('is not a folder'));
      await sort().dropInput(shoot.path);
      expect(now().inputPath, shoot.path);
      expect(now().notice, isNull);
    });

    test('the folder itself as the place for the copies means moving',
        () async {
      takePairs(1);
      await choose();
      await copyTo(tempFolder().path);
      expect(now().movesFiles, isFalse);
      await copyTo('${shoot.path}${p.separator}');
      expect(now().movesFiles, isTrue);

      final link = linkOrSkip(p.join(tempFolder().path, 'link'), shoot.path);
      if (link == null) return;
      await copyTo(link.path);
      expect(now().movesFiles, isTrue);
    });

    test('another place for the copies leaves the plan in view meanwhile',
        () async {
      takePairs(1);
      await choose();
      final states = watch();
      await copyTo(tempFolder().path);
      expect(states.first.planning, isFalse);
      expect(states[1].planning, isTrue);
      expect(states.map((state) => state.plan), everyElement(isNotNull));

      // But what is known of one folder says nothing about the next.
      await sort().setInput(tempFolder().path);
      expect(now().plan, isNull);
    });

    test('a folder window that is still open can’t disturb a sort', () async {
      takePairs(50);
      await choose();
      for (final answer in [
        () => folderWindow().choose(tempFolder().path),
        () => folderWindow().refuse('Not that one.'),
      ]) {
        for (final pick in [sort().pickInput, sort().pickOutput]) {
          final picking = pick();
          final sorting = sort().start();
          answer();
          await picking;
          expect(now().phase, SortPhase.sorting);
          expect(now().inputPath, shoot.path);
          expect(now().outputPath, isNull);
          expect(now().notice, isNull);
          await sorting;
          await sort().undo();
        }
      }
    });

    test('an answer from before the sort leaves its report and Undo alone',
        () async {
      takePairs(2);
      await choose();
      for (final answer in [
        () => folderWindow().choose(tempFolder().path),
        () => folderWindow().refuse('Not that one.'),
      ]) {
        for (final pick in [sort().pickInput, sort().pickOutput]) {
          var picking = pick();
          await sort().start();
          answer();
          await picking;
          expect(now().phase, SortPhase.done);
          expect(now().inputPath, shoot.path);
          expect(now().outputPath, isNull);
          expect(now().notice, isNull);
          expect(now().result!.canUndo, isTrue);

          // What could not be put back has to be seen as well.
          picking = pick();
          await sort().undo();
          answer();
          await picking;
          expect(now().phase, SortPhase.undone);
          expect(now().inputPath, shoot.path);
          expect(now().outputPath, isNull);
          expect(now().notice, isNull);
        }
      }
    });

    test('so does a dropped folder on a drive that is slow to answer',
        () async {
      takePairs(1);
      await choose();
      final other = tempFolder();
      final answer = Completer<FileSystemEntityType>();
      final dropping = IOOverrides.runZoned(
        () => sort().dropInput(other.path),
        fseGetType: (_, _) => answer.future,
      );
      await sort().start();
      answer.complete(FileSystemEntityType.directory);
      await dropping;
      expect(now().phase, SortPhase.done);
      expect(now().inputPath, shoot.path);
      expect(now().result!.canUndo, isTrue);

      await sort().dropInput(other.path);
      expect(now().inputPath, other.path);
    });
  });

  group('Reading the folder again', () {
    test('counts what came in, and keeps all that was chosen', () async {
      takePairs(1);
      final backup = tempFolder();
      await choose();
      await copyTo(backup.path);
      sort().setOnConflict(ConflictPolicy.keepBoth);
      put(shoot, 'IMG_2.ARW');
      final states = watch();
      await sort().refresh();
      expect(now().plan!.photoCount, 3);
      expect(now().outputPath, backup.path);
      expect(now().onConflict, ConflictPolicy.keepBoth);
      // Nothing blinks when nothing is new.
      expect(states, hasLength(1));
    });

    test('finds a folder that was gone, and knows where the copies went',
        () async {
      takePairs(1);
      final backup = tempFolder();
      await choose();
      await copyTo(backup.path);
      final elsewhere = shoot.renameSync('${shoot.path}_away');
      await sort().refresh();
      expect(now().phase, SortPhase.error);
      expect(now().plan, isNull);
      expect(
        now().message,
        'This folder can’t be read. It may have been moved, or its drive may '
        'be disconnected.',
      );

      elsewhere.renameSync(shoot.path);
      final trying = sort().refresh();
      expect(now().planning, isTrue);
      await trying;
      expect(now().phase, SortPhase.idle);
      expect(now().message, isNull);
      expect(now().plan!.photoCount, 2);
      expect(now().outputPath, backup.path);
    });

    test('says which folder it is when the one for the copies is gone',
        () async {
      takePairs(1);
      final backup = tempFolder();
      await choose();
      await copyTo(backup.path);
      backup.deleteSync();
      await sort().refresh();
      expect(now().phase, SortPhase.error);
      expect(now().message, startsWith('“${name(backup)}” can’t be used.'));

      sort().clearOutput();
      await counted();
      expect(now().phase, SortPhase.idle);
      expect(now().plan!.photoCount, 2);
    });

    test('leaves a sort and its report alone', () async {
      takePairs(50);
      await choose();
      final sorting = sort().start();
      await sort().refresh();
      expect(now().phase, SortPhase.sorting);
      await sorting;
      final report = now();
      put(shoot, 'IMG_99.ARW');
      await sort().refresh();
      expect(now(), same(report));
    });

    test('keeps saying what an undo did', () async {
      takePairs(1);
      await choose();
      await sort().start();
      await sort().undo();
      put(shoot, 'IMG_2.ARW');
      await sort().refresh();
      expect(now().phase, SortPhase.undone);
      expect(now().undo!.restored, 2);
      expect(now().plan!.photoCount, 3);
    });
  });

  group('Sorting', () {
    test('moves the photos and says how far it is', () async {
      takePairs(3);
      put(shoot, 'IMG_1.xmp');
      await choose();
      final states = watch();
      await sort().start();
      expect(
        namesIn(shoot),
        [
          for (final (folder, extensions) in [
            ('JPG', ['JPG']),
            ('RAW', ['ARW', 'xmp']),
          ])
            for (var i = 1; i <= 3; i++)
              for (final extension in extensions)
                if (extension != 'xmp' || i == 1)
                  '$folder/IMG_$i.$extension',
        ]..sort(),
      );
      final steps = states.map((state) => state.progress).nonNulls;
      expect(steps.first.current, 1);
      expect(steps.last.current, 6);
      expect(steps.last.total, 6);
      expect(now().phase, SortPhase.done);
      expect(now().progress, isNull);
      expect(now().result!.photoCount, 6);
      expect(now().result!.sidecarCount, 1);
    });

    test('leaves edits where they are when told to', () async {
      takePairs(1);
      put(shoot, 'IMG_1.xmp');
      await choose();
      sort().setIncludeSidecars(false);
      await sort().start();
      expect(namesIn(shoot), ['IMG_1.xmp', 'JPG/IMG_1.JPG', 'RAW/IMG_1.ARW']);
    });

    test('does one thing at a time', () async {
      takePairs(50);
      await choose();
      final sorting = sort().start();
      final running = now();
      await sort().start();
      await sort().undo();
      await sort().setInput(tempFolder().path);
      await sort().dropInput(tempFolder().path);
      sort()
        ..clearOutput()
        ..setIncludeSidecars(false)
        ..setOnConflict(ConflictPolicy.keepBoth)
        ..startOver();
      expect(now().inputPath, running.inputPath);
      expect(now().includeSidecars, running.includeSidecars);
      expect(now().onConflict, running.onConflict);
      expect(now().busy, isTrue);
      await sorting;
      expect(now().result!.photoCount, 100);
    });

    test('that is stopped, carried on and undone leaves no trace', () async {
      takePairs(4);
      put(shoot, 'IMG_3.xmp');
      final before = treeOf(shoot);
      await choose();
      atFirstPhoto(sort().cancel);
      await sort().start();
      expect(now().phase, SortPhase.cancelled);
      expect(now().result!.photoCount, 2);
      expect(now().result!.total, 8);

      // Stopped once more on the way.
      atFirstPhoto(sort().cancel);
      final carryingOn = sort().start();
      expect(now().phase, SortPhase.sorting);
      expect(now().result!.photoCount, 2, reason: 'what was done stays');
      await carryingOn;
      expect(now().phase, SortPhase.cancelled);
      expect(now().result!.photoCount, 4);
      expect(now().result!.total, 8);

      await sort().start();
      expect(now().phase, SortPhase.done);
      expect(now().result!.photoCount, 8);
      expect(now().result!.sidecarCount, 1);
      expect(now().result!.total, 8);
      expect(now().result!.isComplete, isTrue);

      await sort().undo();
      expect(now().phase, SortPhase.undone);
      expect(now().undo!.restored, 9);
      expect(now().undo!.failures, isEmpty);
      expect(now().result, isNull);
      expect(treeOf(shoot), before);
      // And from the start again.
      expect(now().plan!.photoCount, 8);
      expect(now().planning, isFalse);
    });

    test('that copies can be carried on too, and counts no photo twice',
        () async {
      takePairs(4);
      final before = treeOf(shoot);
      final backup = tempFolder();
      put(backup, 'RAW/IMG_4.ARW', 'content of IMG_4.ARW');
      await choose();
      await copyTo(backup.path);
      for (final copied in [2, 2, 7]) {
        if (copied == 2) atFirstPhoto(sort().cancel);
        await sort().start();
        expect(now().result!.photoCount, copied);
        expect(now().result!.total, 8);
      }
      expect(now().result!.alreadyThere, 1);
      expect(now().result!.isComplete, isTrue);
      expect(now().result!.canUndo, isFalse);
      expect(treeOf(shoot), before);
      expect(namesIn(backup), hasLength(8));
    });

    test('that failed for some photos can be tried again', () async {
      takePairs(3);
      final before = treeOf(shoot);
      final obstacle = put(shoot, 'RAW', 'not a folder');
      await choose();
      await sort().start();
      expect(now().phase, SortPhase.done);
      expect(now().result!.photoCount, 3);
      expect(now().result!.failures, hasLength(3));

      obstacle.deleteSync();
      await sort().start();
      expect(now().result!.photoCount, 6);
      expect(now().result!.failures, isEmpty);
      expect(now().result!.total, 6);

      await sort().undo();
      expect(treeOf(shoot), before);
    });

    test('brings in photos under numbered names, but only this once', () async {
      takePairs(3);
      put(shoot, 'RAW/IMG_2.ARW', 'another photo');
      final before = treeOf(shoot);
      await choose();
      await sort().start();
      expect(now().result!.photoCount, 4);
      expect(now().result!.conflicts, hasLength(2));

      await sort().start(onConflict: ConflictPolicy.keepBoth);
      expect(now().onConflict, ConflictPolicy.skip);
      expect(settings().sortKeepBoth, isFalse);
      expect(now().result!.photoCount, 6);
      expect(now().result!.renamed, 2);
      expect(now().result!.conflicts, isEmpty);
      expect(now().result!.total, 6);
      expect(namesIn(shoot), contains('RAW/IMG_2 (1).ARW'));

      await sort().undo();
      expect(treeOf(shoot), before);
    });

    test('of nothing but edits can be tried again and undone', () async {
      for (final name in ['RAW/IMG_1.ARW', 'RAW/IMG_2.ARW', 'IMG_1.xmp']) {
        put(shoot, name);
      }
      put(shoot, 'IMG_2.xmp');
      final before = treeOf(shoot);
      final obstacle = put(shoot, 'RAW/IMG_2.xmp', 'other edits');
      await choose();
      expect(now().plan!.isEmpty, isTrue);
      expect(now().plan!.sidecarCount, 2);

      sort().setIncludeSidecars(false);
      await sort().start(includeSidecars: true);
      expect(now().includeSidecars, isFalse);
      expect(now().phase, SortPhase.done);
      expect(now().result!.sidecarCount, 1);
      expect(now().result!.failures, hasLength(1));

      obstacle.deleteSync();
      await sort().start(includeSidecars: true);
      expect(now().result!.sidecarCount, 2);
      expect(now().result!.failures, isEmpty);

      await sort().undo();
      expect(now().undo!.restored, 2);
      expect(now().undo!.failures, isEmpty);
      expect(treeOf(shoot), before);
      expect(now().plan!.sidecarCount, 2);
    });

    test('of a folder that was emptied says what is there now', () async {
      takePairs(1);
      await choose();
      for (final file in shoot.listSync()) {
        file.deleteSync();
      }
      await sort().start();
      expect(now().phase, SortPhase.idle);
      expect(now().result, isNull);
      expect(now().plan!.isEmpty, isTrue);
    });

    test('does not take photos that went away for sorted ones', () async {
      takePairs(3);
      final backup = tempFolder();
      await choose();
      await copyTo(backup.path);
      atFirstPhoto(sort().cancel);
      await sort().start();
      final report = now().result;

      // The card is taken out, and its folder stays as an empty one.
      final card = Directory('${shoot.path}_card');
      shoot.renameSync(card.path);
      addTearDown(() => card.deleteSync(recursive: true));
      shoot.createSync();
      await sort().start();
      expect(now().result, same(report));
      expect(now().phase, SortPhase.cancelled);
      const gone = 'are no longer there.';
      expect(now().notice, endsWith(gone));

      // Another card has fewer photos.
      put(shoot, 'IMG_7.ARW');
      await sort().start();
      expect(now().result!.photoCount, 3);
      expect(now().notice, endsWith(gone));
      put(shoot, 'IMG_8.ARW');
      await sort().start();
      expect(now().result!.photoCount, 4);
      expect(now().notice, isNull);
    });

    test('misses no photos when it was stopped before it could look for them',
        () async {
      takePairs(2);
      put(shoot, 'RAW/IMG_1.ARW', 'another photo');
      await choose();
      await sort().start();
      final report = now().result;
      expect(report!.conflicts, hasLength(2));

      final otherWindow = await PathLock.ofShoot(shoot);
      final waiting = sort().start(onConflict: ConflictPolicy.keepBoth);
      sort().cancel();
      await waiting;
      otherWindow!.release();
      expect(now().notice, isNull);
      expect(now().result, same(report));

      await sort().start(onConflict: ConflictPolicy.keepBoth);
      expect(now().result!.photoCount, 4);
    });

    test('says in plain words that a folder is gone', () async {
      takePairs(1);
      final backup = tempFolder();
      await choose();
      await copyTo(backup.path);
      backup.deleteSync();
      await sort().start();
      expect(now().phase, SortPhase.error);
      expect(
        now().message,
        '“${name(backup)}” can’t be used. It may have been moved, or its drive '
        'may be disconnected.',
      );
      // It could be made anew, but nobody would look for photos there.
      expect(backup.existsSync(), isFalse);

      sort().clearOutput();
      await counted();
      shoot.deleteSync(recursive: true);
      await sort().start();
      expect(now().phase, SortPhase.error);
      expect(now().message, startsWith('This folder can’t be read.'));
    });

    test('keeps its report when it can’t be carried on, and then undoes it all',
        () async {
      takePairs(3);
      final before = treeOf(shoot);
      await choose();
      atFirstPhoto(sort().cancel);
      await sort().start();
      final report = now().result;
      final elsewhere = shoot.renameSync('${shoot.path}_away');
      await sort().start();
      expect(now().phase, SortPhase.cancelled);
      expect(now().result, same(report));
      expect(now().notice, startsWith('This folder can’t be read.'));

      elsewhere.renameSync(shoot.path);
      await sort().start();
      expect(now().notice, isNull);
      expect(now().result!.photoCount, 6);
      await sort().undo();
      expect(treeOf(shoot), before);
    });

    test('that loses its drive on the way can be carried on', () async {
      takePairs(20);
      final before = treeOf(shoot);
      await choose();
      final away = '${shoot.path}_away';
      atFirstPhoto(() => shoot.renameSync(away));
      await sort().start();
      expect(now().phase, SortPhase.done);
      expect(now().result!.stoppedReason, contains('disconnected'));
      expect(now().result!.isComplete, isFalse);
      expect(now().result!.total, 40);

      Directory(away).renameSync(shoot.path);
      await sort().start();
      expect(now().result!.stoppedReason, isNull);
      expect(now().result!.failures, isEmpty);
      expect(now().result!.photoCount, 40);
      expect(now().result!.total, 40);
      await sort().undo();
      expect(treeOf(shoot), before);
    });
  });

  group('Afterwards', () {
    test('a photo whose old place is taken stays, and is told of', () async {
      takePairs(2);
      await choose();
      await sort().start();
      put(shoot, 'IMG_1.ARW', 'a new photo');
      await sort().undo();
      expect(now().undo!.restored, 2);
      expect(
        [for (final failure in now().undo!.failures) failure.path],
        unorderedEquals([
          p.join(shoot.path, 'RAW', 'IMG_1.ARW'),
          // Next to the new photo, it would look like a part of that.
          p.join(shoot.path, 'JPG', 'IMG_1.JPG'),
        ]),
      );
      expect(
        namesIn(shoot),
        containsAll(['RAW/IMG_1.ARW', 'JPG/IMG_1.JPG', 'IMG_2.ARW']),
      );
    });

    test('something else to choose puts the report away', () async {
      takePairs(1);
      final choices = <String, void Function()>{
        'a folder': () => sort().setInput(tempFolder().path),
        'a destination': () => sort().clearOutput(),
        'nothing yet': () => sort().startOver(),
      };
      for (final MapEntry(key: choice, value: choose_) in choices.entries) {
        await choose();
        await sort().start();
        expect(now().result, isNotNull);
        choose_();
        expect(now().result, isNull, reason: choice);
        expect(now().phase, SortPhase.idle, reason: choice);
        await counted();
        for (final folder in ['RAW', 'JPG']) {
          for (final file in Directory(p.join(shoot.path, folder)).listSync()) {
            file.renameSync(p.join(shoot.path, p.basename(file.path)));
          }
        }
      }
      expect(now().inputPath, isNull);
    });
  });
}
