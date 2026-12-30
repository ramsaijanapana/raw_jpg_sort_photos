import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/path_lock.dart';
import 'package:photo_sorter/core/sorter.dart';
import 'package:photo_sorter/services/folder_access_service.dart';
import 'package:photo_sorter/services/prefs_service.dart';
import 'package:photo_sorter/state/cull_controller.dart';

import 'state_support.dart';

void main() {
  late ProviderContainer app;
  late Directory shoot;

  CullState now() => app.read(cullControllerProvider);
  CullController cull() => app.read(cullControllerProvider.notifier);
  SlowDrive drive() => app.read(folderAccessProvider) as SlowDrive;

  /// The photo on the screen.
  String? shown() => now().currentPair?.id;

  /// What the file says.
  Map<String, dynamic> savedIn(Directory folder) {
    final file = File(p.join(folder.path, cullSessionFileName));
    return file.existsSync()
        ? jsonDecode(file.readAsStringSync()) as Map<String, dynamic>
        : const {};
  }

  /// Puts `IMG_1.ARW` to `IMG_<count>.ARW` into [folder], with [decisions]
  /// from an earlier time.
  void fill(
    Directory folder,
    int count, {
    Map<String, String> decisions = const {},
  }) {
    for (var i = 1; i <= count; i++) {
      put(folder, 'IMG_$i.ARW');
    }
    if (decisions.isNotEmpty) {
      put(folder, cullSessionFileName, jsonEncode(decisions));
    }
  }

  Future<void> open(int count, {Map<String, String> decisions = const {}}) {
    fill(shoot, count, decisions: decisions);
    return cull().openFolder(shoot.path);
  }

  /// Makes [folder] refuse to take decisions until the result is deleted.
  Directory refuseDecisions(Directory folder) {
    final file = File(p.join(folder.path, cullSessionFileName));
    if (file.existsSync()) file.deleteSync();
    return Directory(file.path)..createSync();
  }

  /// Longer than it takes to go to the next photo.
  Future<void> longEnough() => Future.delayed(advanceDelay * 3);

  setUp(() async {
    shoot = tempFolder();
    app = await startApp(
      overrides: [
        folderAccessProvider
            .overrideWith((ref) => SlowDrive(ref.read(prefsServiceProvider))),
      ],
    );
  });

  group('A folder', () {
    test('opens at the first photo that is not decided on', () async {
      await open(4, decisions: {'IMG_1': 'keep', 'IMG_2': 'skip'});
      expect(now().dir!.path, shoot.path);
      expect(now().pairs, hasLength(4));
      expect(shown(), 'IMG_3');
      expect((now().keptCount, now().skipCount, now().undecidedCount), (1, 1, 2));
      expect(now().loading, isFalse);
      expect(app.read(prefsServiceProvider).lastCullDir, shoot.path);
    });

    test('opens at the first photo when all are decided on', () async {
      await open(2, decisions: {'IMG_1': 'keep', 'IMG_2': 'skip'});
      expect(shown(), 'IMG_1');
    });

    test('that can’t be read leaves the open one as it is', () async {
      await open(3);
      cull().goto(1);
      await cull().openFolder(p.join(shoot.path, 'gone'));
      expect(
        now().error,
        '“gone” can’t be opened. It may have been moved, or its drive may be '
        'disconnected.',
      );
      expect(now().loading, isFalse);
      expect(now().dir!.path, shoot.path);
      expect(shown(), 'IMG_2');
      await cull().keep();
      expect(savedIn(shoot), {'IMG_2': 'keep'});

      cull().dismissNotice();
      expect(now().error, isNull);
    });

    test('is not replaced by one that was asked for before it', () async {
      final first = tempFolder();
      fill(first, 2);
      drive().hold = Completer();
      final opening = cull().openFolder(first.path);
      final released = drive().hold!;
      drive().hold = null;
      await open(3);
      released.complete();
      await opening;
      expect(now().dir!.path, shoot.path);
      expect(now().pairs, hasLength(3));
    });

    test('passes on what happened to earlier decisions', () async {
      put(shoot, cullSessionFileName, '{"IMG_1":"keep","IMG_2":"sk');
      await open(2);
      expect(now().keptCount, 1);
      expect(now().notice, contains('1 decision was recovered'));
    });

    test('gets no decision that was made on the photos before it', () async {
      final next = tempFolder();
      fill(next, 3);
      await open(3);

      // The person goes on while the next folder is read, and the last
      // decision would lead to another photo in a moment.
      drive().hold = Completer();
      final opening = cull().openFolder(next.path);
      await cull().keep();
      drive().hold!.complete();
      await opening;
      expect(savedIn(shoot), {'IMG_1': 'keep'});
      expect(savedIn(next), isEmpty);
      expect(now().flags, isEmpty);
      await longEnough();
      expect(shown(), 'IMG_1');

      expect(now().canUndo, isFalse);
      await cull().undo();
      expect(savedIn(shoot), {'IMG_1': 'keep'});
    });
  });

  group('Moving about', () {
    test('ends at the first and the last photo', () async {
      // Nor does it go anywhere without a folder.
      cull()
        ..goto(5)
        ..nav(1)
        ..first()
        ..last();
      expect(now().index, 0);

      await open(3);
      cull().goto(99);
      expect(shown(), 'IMG_3');
      cull().nav(1);
      expect(shown(), 'IMG_3');
      cull().goto(-1);
      expect(shown(), 'IMG_1');
      cull().nav(-1);
      expect(shown(), 'IMG_1');
    });

    test('skips what the filter leaves out', () async {
      await open(
        6,
        decisions: {'IMG_2': 'keep', 'IMG_4': 'keep', 'IMG_5': 'keep'},
      );
      cull().setFilter(CullFilter.keep);
      expect([for (final i in now().visible) i], [1, 3, 4]);
      // From the first photo to the nearest one that passes.
      expect(shown(), 'IMG_2');
      cull().nav(1);
      expect(shown(), 'IMG_4');
      cull().nav(-5);
      expect(shown(), 'IMG_2');
      cull().last();
      expect(shown(), 'IMG_5');
      cull().first();
      expect(shown(), 'IMG_2');

      // There is none after this one, so it is the nearest before it.
      cull()
        ..setFilter(CullFilter.all)
        ..last()
        ..setFilter(CullFilter.keep);
      expect(shown(), 'IMG_5');

      // Nothing passes: the photo stays.
      cull().setFilter(CullFilter.skip);
      expect(now().visible, isEmpty);
      expect(shown(), 'IMG_5');
      cull()
        ..nav(1)
        ..first()
        ..last();
      expect(shown(), 'IMG_5');
    });

    test('is not cut short by the step that follows a decision', () async {
      await open(5);
      final saved = cull().keep();
      cull().goto(3);
      await saved;
      await longEnough();
      expect(shown(), 'IMG_4');
    });
  });

  group('A decision', () {
    test('is saved at once, and so is taking it back', () async {
      await open(3);
      await cull().keep();
      expect(savedIn(shoot), {'IMG_1': 'keep'});
      await cull().setFlagAt(2, CullFlag.skip);
      expect(savedIn(shoot), {'IMG_1': 'keep', 'IMG_3': 'skip'});
      cull().goto(0);
      await cull().unflag();
      expect(savedIn(shoot), {'IMG_3': 'skip'});
      expect(shown(), 'IMG_1');
      // There is no such photo.
      await cull().setFlagAt(3, CullFlag.keep);
      expect(savedIn(shoot), {'IMG_3': 'skip'});
    });

    test('for a photo that is elsewhere now is kept but not counted', () async {
      await open(2, decisions: {'IMG_9': 'keep'});
      expect(now().keptCount, 0);
      expect(now().undecidedCount, 2);
      await cull().skip();
      expect(savedIn(shoot), {'IMG_9': 'keep', 'IMG_1': 'skip'});
    });

    /// The photo that is shown a moment after keeping the current one.
    Future<String?> afterKeeping() async {
      await cull().keep();
      await longEnough();
      return shown();
    }

    test('leads to the next photo without one', () async {
      await open(5, decisions: {'IMG_2': 'skip', 'IMG_3': 'keep'});
      expect(await afterKeeping(), 'IMG_4');
      expect(await afterKeeping(), 'IMG_5');
      // Not back to an earlier one.
      cull().goto(0);
      await cull().unflag();
      cull().goto(4);
      expect(await afterKeeping(), 'IMG_5');

      // Unless only those without a decision are on show.
      cull().setFilter(CullFilter.undecided);
      expect(shown(), 'IMG_1');
      expect(await afterKeeping(), 'IMG_1');
      expect(now().visible, isEmpty);
    });

    test('leads round to the photos that are left', () async {
      await open(4);
      cull()
        ..setFilter(CullFilter.undecided)
        ..goto(2);
      expect(await afterKeeping(), 'IMG_4');
      expect(await afterKeeping(), 'IMG_1');
    });

    test('leads to the next of the skipped photos when those are on show',
        () async {
      await open(
        5,
        decisions: {'IMG_1': 'skip', 'IMG_2': 'keep', 'IMG_4': 'skip'},
      );
      cull()
        ..setFilter(CullFilter.skip)
        ..first();
      expect(await afterKeeping(), 'IMG_4');
    });

    test('that follows quickly on another does not skip a photo', () async {
      await open(4);
      unawaited(cull().keep());
      await Future<void>.delayed(advanceDelay ~/ 4);
      unawaited(cull().skip());
      await Future<void>.delayed(advanceDelay ~/ 4);
      await cull().keep();
      await longEnough();
      // However long those waits took, no photo was left behind.
      expect(now().index, now().decidedCount);
    });
  });

  group('Undo', () {
    test('takes back one decision after the other, going to its photo',
        () async {
      await open(3);
      await cull().setFlagAt(0, CullFlag.keep);
      await cull().setFlagAt(0, CullFlag.skip);
      await cull().setFlagAt(2, CullFlag.skip);
      expect(savedIn(shoot), {'IMG_1': 'skip', 'IMG_3': 'skip'});

      await cull().undo();
      expect(shown(), 'IMG_3');
      expect(savedIn(shoot), {'IMG_1': 'skip'});
      await cull().undo();
      expect(shown(), 'IMG_1');
      expect(savedIn(shoot), {'IMG_1': 'keep'});
      expect(now().canUndo, isTrue);
      await cull().undo();
      expect(savedIn(shoot), isEmpty);
      expect(now().canUndo, isFalse);
      await cull().undo();
      expect(now().flags, isEmpty);
    });

    test('stays where it went', () async {
      await open(3);
      await cull().keep();
      await cull().undo();
      await longEnough();
      expect(shown(), 'IMG_1');
    });
  });

  group('Decisions that can’t be saved', () {
    test('stay on the screen, and are saved once that works again', () async {
      await open(4);
      final obstacle = refuseDecisions(shoot);
      await cull().keep();
      expect(now().saveFailed, isTrue);
      await cull().setFlagAt(1, CullFlag.skip);
      expect((now().keptCount, now().skipCount), (1, 1));
      expect(await cull().finishSaving(), isFalse);
      expect(now().saveFailed, isTrue);

      obstacle.deleteSync();
      expect(await cull().finishSaving(), isTrue);
      expect(now().saveFailed, isFalse);
      expect(savedIn(shoot), {'IMG_1': 'keep', 'IMG_2': 'skip'});
      // Nothing is left to save.
      expect(await cull().finishSaving(), isTrue);
    });

    test('do not end up on another card in the same place', () async {
      await open(2);
      // The card is out, and the next one is in.
      final card = shoot.renameSync('${shoot.path}_card');
      addTearDown(() => card.deleteSync(recursive: true));
      await cull().keep();
      expect(now().saveFailed, isTrue);
      shoot.createSync();
      put(shoot, 'IMG_7.ARW');
      expect(await cull().finishSaving(), isFalse);
      expect(namesIn(shoot), ['IMG_7.ARW']);

      shoot.deleteSync(recursive: true);
      card.renameSync(shoot.path);
      expect(await cull().finishSaving(), isTrue);
      expect(savedIn(shoot), {'IMG_1': 'keep'});
      // For the cleaning up.
      card.createSync();
    });

    test('are not lost in silence when another folder is opened meanwhile',
        () async {
      final next = tempFolder();
      fill(next, 1);
      final lost = 'Your latest decisions in “${p.basename(shoot.path)}” could '
          'not be saved.';

      // The answer of the card is here before the next folder is.
      await open(2);
      final obstacle = refuseDecisions(shoot);
      drive().hold = Completer();
      final opening = cull().openFolder(next.path);
      await cull().keep();
      expect(now().saveFailed, isTrue);
      drive().hold!.complete();
      await opening;
      expect(now().dir!.path, next.path);
      expect(now().saveFailed, isFalse);
      expect(now().notice, lost);

      // Or it takes longer: something large is written there first.
      obstacle.deleteSync();
      await cull().openFolder(shoot.path);
      expect(now().notice, isNull);
      refuseDecisions(shoot);
      unawaited(
        CullSession({for (var i = 0; i < 100000; i++) '$i': CullFlag.keep})
            .save(shoot),
      );
      final saving = cull().keep();
      await cull().openFolder(next.path);
      await saving;
      expect(now().dir!.path, next.path);
      expect(now().saveFailed, isFalse);
      expect(now().notice, lost);
    });

    test('are not told of again once they were given up', () async {
      await open(2);
      refuseDecisions(shoot);
      await cull().keep();
      expect(now().saveFailed, isTrue);
      final next = tempFolder();
      fill(next, 1);
      await cull().openFolder(next.path);
      expect(now().saveFailed, isFalse);
      expect(now().notice, isNull);
      expect(await cull().finishSaving(), isTrue);
    });
  });

  group('Another card in the same place', () {
    late Directory cardA;

    /// Three photos with the names that every camera of this model gives them.
    void shootWith(String camera) {
      for (var i = 1; i <= 3; i++) {
        put(shoot, 'DSC0000$i.ARW', 'photo $i of camera $camera');
      }
    }

    void changeCards() {
      cardA = shoot.renameSync('${shoot.path}_A');
      addTearDown(() => cardA.deleteSync(recursive: true));
      shootWith('B, which has other photos');
    }

    setUp(() async {
      shootWith('A');
      await cull().openFolder(shoot.path);
      await cull().setFlagAt(0, CullFlag.skip);
    });

    test('gets no decision with the next one that is made', () async {
      changeCards();
      expect(await cull().isStillThere(), isFalse);
      await cull().setFlagAt(1, CullFlag.keep);
      expect(now().saveFailed, isTrue);
      expect(savedIn(shoot), isEmpty);
      expect(savedIn(cardA), {'DSC00001': 'skip'});
    });

    test('nor when the window comes back after saving has failed', () async {
      final away = shoot.renameSync('${shoot.path}_A');
      expect(await cull().isStillThere(), isTrue);
      await cull().setFlagAt(1, CullFlag.keep);
      expect(now().saveFailed, isTrue);
      expect(await cull().finishSaving(), isFalse);

      shootWith('B, which has other photos');
      expect(await cull().finishSaving(), isFalse);
      expect(savedIn(shoot), isEmpty);

      shoot.deleteSync(recursive: true);
      away.renameSync(shoot.path);
      expect(await cull().finishSaving(), isTrue);
      expect(savedIn(shoot), {'DSC00001': 'skip', 'DSC00002': 'keep'});
    });

    test('is a new folder when it is read', () async {
      cull().goto(2);
      await cull().setFlagAt(2, CullFlag.keep);
      changeCards();
      put(shoot, cullSessionFileName, '{"DSC00001":"keep"}');
      await cull().reload();
      expect(now().flags, {'DSC00001': CullFlag.keep});
      expect(shown(), 'DSC00002');
      expect(now().canUndo, isFalse);
      expect(now().notice, isNull);
      expect(await cull().isStillThere(), isTrue);
      await cull().keep();
      expect(savedIn(shoot), {'DSC00001': 'keep', 'DSC00002': 'keep'});
      expect(savedIn(cardA), {'DSC00001': 'skip', 'DSC00003': 'keep'});
    });

    test('is told of when decisions on the first one get lost', () async {
      changeCards();
      final reading = cull().reload();
      await cull().setFlagAt(1, CullFlag.keep);
      await reading;
      expect(now().decidedCount, 0);
      expect(savedIn(shoot), isEmpty);
      expect(
        now().notice,
        'Your latest decisions in “${p.basename(shoot.path)}” could not be '
        'saved.',
      );
    });

    test('is not suspected when all photos were edited', () async {
      cull().goto(2);
      shootWith('A, but with a rating');
      expect(await cull().isStillThere(), isTrue);
      await cull().setFlagAt(1, CullFlag.keep);
      expect(now().saveFailed, isFalse);
      await cull().reload();
      expect(shown(), 'DSC00003');
      expect(now().decidedCount, 2);
    });

    test('is not suspected when no folder is open', () async {
      final other = await startApp();
      expect(
        await other.read(cullControllerProvider.notifier).isStillThere(),
        isTrue,
      );
    });
  });

  group('Reading the folder again', () {
    test('shows what came in and stays on the photo', () async {
      await open(3);
      cull().goto(1);
      await cull().skip();
      cull()
        ..setFilter(CullFilter.skip)
        ..goto(1);
      put(shoot, 'IMG_0.ARW');
      await cull().reload();
      expect(now().pairs, hasLength(4));
      expect(shown(), 'IMG_2');
      expect(now().filter, CullFilter.skip);
      expect(now().skipCount, 1);
      await cull().undo();
      expect(savedIn(shoot), isEmpty);
    });

    test('goes to the nearest photo when the one on the screen is gone',
        () async {
      await open(5);
      cull().goto(2);
      File(p.join(shoot.path, 'IMG_3.ARW')).deleteSync();
      await cull().reload();
      expect(shown(), 'IMG_4');
      cull().goto(3);
      File(p.join(shoot.path, 'IMG_5.ARW')).deleteSync();
      await cull().reload();
      expect(shown(), 'IMG_4');
    });

    test('tells when it is gone, and finds it when it is back', () async {
      await open(3);
      await cull().keep();
      cull().goto(2);
      final away = shoot.renameSync('${shoot.path}_away');
      await cull().reload();
      expect(
        now().error,
        startsWith('“${p.basename(shoot.path)}” can’t be opened.'),
      );
      expect(now().pairs, hasLength(3));
      expect(now().keptCount, 1);

      away.renameSync(shoot.path);
      await cull().reload();
      expect(now().error, isNull);
      expect(shown(), 'IMG_3');
      expect(now().keptCount, 1);
      expect(now().canUndo, isTrue);
    });

    test('loses no decision, whenever it is made', () async {
      const count = 60;
      await open(count);
      for (var i = 0; i < count; i++) {
        final reading = cull().reload();
        await Future<void>.delayed(Duration(microseconds: i * 100));
        await cull().setFlagAt(i, CullFlag.keep);
        await reading;
        expect(now().keptCount, i + 1);
      }
      expect(await cull().finishSaving(), isTrue);
      expect(savedIn(shoot), hasLength(count));
    });

    test('leaves decisions with their photos when others take over their ids',
        () async {
      for (final name in ['IMG_1.CR2', 'IMG_2.CR2', 'IMG_3.CR2']) {
        put(shoot, name, name);
      }
      await cull().openFolder(shoot.path);
      await cull().setFlagAt(0, CullFlag.skip);
      await cull().setFlagAt(1, CullFlag.keep);
      // From another camera. Its name comes first.
      fill(shoot, 3);
      await cull().reload();
      expect(savedIn(shoot), {'IMG_1.CR2': 'skip', 'IMG_2.CR2': 'keep'});
      expect(now().flags, hasLength(2));

      await cull().undo();
      expect(shown(), 'IMG_2.CR2');
      expect(savedIn(shoot), {'IMG_1.CR2': 'skip'});
    });

    test('leaves no file where nothing was decided', () async {
      put(shoot, 'IMG_1.CR2');
      await cull().openFolder(shoot.path);
      fill(shoot, 1);
      await cull().reload();
      expect(namesIn(shoot), ['IMG_1.ARW', 'IMG_1.CR2']);
    });

    test('knows a JPG again that was joined by its RAW', () async {
      for (var i = 1; i <= 3; i++) {
        put(shoot, 'IMG_$i.JPG');
      }
      await cull().openFolder(shoot.path);
      await cull().setFlagAt(1, CullFlag.keep);
      cull().goto(2);
      fill(shoot, 3);
      await cull().reload();
      expect(shown(), 'IMG_3');
      await cull().undo();
      expect(shown(), 'IMG_2');
      expect(savedIn(shoot), isEmpty);
    });
  });

  group('Decisions made elsewhere', () {
    // By another window, another computer or the Python app.
    const theirs = {'IMG_1': 'keep', 'IMG_2': 'skip', 'IMG_3': 'keep'};

    void decideElsewhere() =>
        put(shoot, cullSessionFileName, jsonEncode(theirs));

    /// They have to be in the file, on the screen, and then in the file again.
    Future<void> expectAll() async {
      expect(savedIn(shoot), theirs);
      expect(now().decidedCount, 3);
      await cull().setFlagAt(3, CullFlag.keep);
      expect(savedIn(shoot), {...theirs, 'IMG_4': 'keep'});
    }

    test('count when the folder is read again', () async {
      await open(5);
      decideElsewhere();
      await cull().reload();
      await expectAll();
    });

    test('and when it is sorted', () async {
      await open(5);
      decideElsewhere();
      final result = await sortPhotos(input: shoot, output: shoot);
      await cull().catchUp(shoot.path, moves: result.moves);
      await expectAll();
    });

    test('and when a sort is undone', () async {
      fill(shoot, 5);
      final result = await sortPhotos(input: shoot, output: shoot);
      await cull().openFolder(shoot.path);
      decideElsewhere();
      await undoSort(result);
      await cull().catchUp(shoot.path, moves: [
        for (final move in result.moves)
          FileMove(from: move.to, to: move.from),
      ]);
      await expectAll();
    });

    test('and when photos are copied into it', () async {
      await open(5);
      decideElsewhere();
      final card = tempFolder();
      put(card, 'IMG_9.ARW');
      final result = await sortPhotos(input: card, output: shoot);
      await cull().catchUp(shoot.path, moves: result.moves);
      await expectAll();
    });

    test('but not on a photo that was decided on here since', () async {
      await open(5, decisions: {'IMG_1': 'keep', 'IMG_2': 'keep'});
      final file = p.join(shoot.path, cullSessionFileName);
      final someoneElse = await PathLock.of([file]);
      final reading = cull().catchUp(shoot.path);
      await longEnough();
      // The file is asked for by now. More than once, and back to what it was.
      unawaited(cull().setFlagAt(0, CullFlag.skip));
      unawaited(cull().setFlagAt(0, CullFlag.keep));
      unawaited(cull().setFlagAt(1, CullFlag.undecided));
      someoneElse!.release();
      await reading;
      expect(await cull().finishSaving(), isTrue);
      expect(savedIn(shoot), {'IMG_1': 'keep'});
      expect(now().flags, {'IMG_1': CullFlag.keep});
    });
  });

  group('After a sort', () {
    /// Sorts the open folder, where another `IMG_1` has its name already.
    Future<List<FileMove>> sort() async {
      put(shoot, 'RAW/IMG_1.ARW', 'another photo');
      final result = await sortPhotos(
        input: shoot,
        output: shoot,
        onConflict: ConflictPolicy.keepBoth,
      );
      return result.moves;
    }

    String pathOf(PhotoPair photo) =>
        p.relative(photo.primary.path, from: shoot.path);

    test('decisions, undo and the current photo go with their photos',
        () async {
      await open(3);
      await cull().keep();
      await cull().setFlagAt(1, CullFlag.skip);
      cull().goto(2);
      await cull().catchUp(shoot.path, moves: await sort());
      expect(now().pairs.map(pathOf), containsAll([
        p.join('RAW', 'IMG_1 (1).ARW'),
        p.join('RAW', 'IMG_2.ARW'),
        p.join('RAW', 'IMG_3.ARW'),
      ]));
      expect(shown(), 'IMG_3');
      expect(savedIn(shoot), {'IMG_1 (1)': 'keep', 'IMG_2': 'skip'});
      expect((now().keptCount, now().skipCount), (1, 1));

      await cull().undo();
      expect(shown(), 'IMG_2');
      await cull().undo();
      expect(shown(), 'IMG_1 (1)');
      expect(savedIn(shoot), isEmpty);
    });

    test('so do decisions that are not saved yet', () async {
      await open(3);
      final obstacle = refuseDecisions(shoot);
      await cull().keep();
      final moves = await sort();
      obstacle.deleteSync();
      // One more, still under the old name of the photo.
      await cull().setFlagAt(1, CullFlag.skip);
      await cull().catchUp(shoot.path, moves: moves);
      expect(now().saveFailed, isFalse);
      expect(savedIn(shoot), {'IMG_1 (1)': 'keep', 'IMG_2': 'skip'});
      expect((now().keptCount, now().skipCount), (1, 1));
    });

    /// Brings a photo into the open folder that takes over the id of the one
    /// there, from a card on which it was decided on like [decisions] say.
    Future<List<FileMove>> copyClash(Map<String, String> decisions) async {
      final card = tempFolder();
      fill(card, 1, decisions: decisions);
      final result = await sortPhotos(input: card, output: shoot);
      return result.moves;
    }

    test('a photo that takes over an id has its own decision', () async {
      put(shoot, 'RAW/IMG_1.CR2');
      await cull().openFolder(shoot.path);
      await cull().keep();
      await cull().catchUp(
        shoot.path,
        moves: await copyClash({'IMG_1': 'skip'}),
      );
      const both = {'IMG_1': 'skip', 'RAW/IMG_1.CR2': 'keep'};
      expect(savedIn(shoot), both);
      expect((now().keptCount, now().skipCount), (1, 1));
      // Nothing is left of what this window knew before.
      await cull().setFlagAt(1, CullFlag.undecided);
      await cull().undo();
      expect(savedIn(shoot), both);
    });

    test('nor does it get one that was made just before that is noticed',
        () async {
      put(shoot, 'RAW/IMG_1.CR2');
      await cull().openFolder(shoot.path);
      await cull().keep();
      final moves = await copyClash(const {});
      // Under the old id of the photo, although the file has the new one.
      for (final flag in [CullFlag.skip, CullFlag.keep]) {
        await cull().setFlagAt(0, flag);
      }
      await cull().catchUp(shoot.path, moves: moves);
      expect(savedIn(shoot), {'RAW/IMG_1.CR2': 'keep'});
      expect(now().flags, {'RAW/IMG_1.CR2': CullFlag.keep});
    });

    test('a decision that is taken back just then does not come back',
        () async {
      put(shoot, 'RAW/IMG_1.CR2');
      await cull().openFolder(shoot.path);
      await cull().skip();
      app.listen(cullControllerProvider.select((s) => s.loading), (_, loading) {
        if (loading) cull().undo();
      });
      await cull().catchUp(shoot.path, moves: await copyClash(const {}));
      expect(now().decidedCount, 0);
      expect(savedIn(shoot), isEmpty);
    });

    test('photos put in by hand before it do not get decisions of others',
        () async {
      for (final name in ['IMG_1.CR2', 'IMG_2.CR2', 'IMG_2.NEF']) {
        put(shoot, name);
      }
      await cull().openFolder(shoot.path);
      expect(now().pairs.map((photo) => photo.id), [
        'IMG_1',
        'IMG_2',
        'IMG_2.NEF',
      ]);
      await cull().setFlagAt(0, CullFlag.skip);
      await cull().setFlagAt(2, CullFlag.keep);
      fill(shoot, 1);
      final result = await sortPhotos(input: shoot, output: shoot);
      await cull().catchUp(shoot.path, moves: result.moves);
      expect(savedIn(shoot), {
        'RAW/IMG_1.CR2': 'skip',
        'RAW/IMG_2.NEF': 'keep',
      });
      expect(now().decidedCount, 2);
    });

    test('photos are known again even if they can’t be read right away',
        () async {
      await open(3);
      await cull().setFlagAt(0, CullFlag.keep);
      cull().goto(2);
      final moves = await sort();
      final away = shoot.renameSync('${shoot.path}_away');
      await cull().catchUp(shoot.path, moves: moves);
      expect(now().error, isNotNull);
      away.renameSync(shoot.path);
      await cull().reload();
      expect(shown(), 'IMG_3');
      await cull().undo();
      expect(shown(), 'IMG_1 (1)');
      expect(savedIn(shoot), isEmpty);
    });

    test('decisions are still there when the file could not be changed',
        () async {
      await open(3);
      await cull().keep();
      final file = File(p.join(shoot.path, cullSessionFileName));
      if (!lockOrSkip(file)) return;
      final moves = await sort();
      await cull().catchUp(shoot.path, moves: moves);
      expect(now().flags, {'IMG_1 (1)': CullFlag.keep});
      expect(now().saveFailed, isTrue);
      unlock(file);
      expect(await cull().finishSaving(), isTrue);
      expect(savedIn(shoot), {'IMG_1 (1)': 'keep'});
    });

    test('the folder is known by any name, but others are left alone',
        () async {
      await open(3);
      final before = now();
      final other = tempFolder();
      fill(other, 1);
      await cull().catchUp(other.path);
      // Nor do the photos beside it matter.
      await cull().catchUp(p.dirname(shoot.path));
      expect(now(), same(before));

      final link = linkOrSkip(p.join(tempFolder().path, 'link'), shoot.path);
      if (link == null) return;
      final moves = await sort();
      await cull().catchUp(link.path, moves: [
        for (final move in moves)
          FileMove(
            from: p.join(link.path, p.relative(move.from, from: shoot.path)),
            to: p.join(link.path, p.relative(move.to, from: shoot.path)),
          ),
      ]);
      expect(now().dir!.path, shoot.path);
      expect(shown(), 'IMG_1 (1)');
    });

    test('a subfolder that got photos shows them', () async {
      final raw = Directory(p.join(shoot.path, 'RAW'))..createSync();
      fill(shoot, 3);
      await cull().openFolder(raw.path);
      expect(now().pairs, isEmpty);
      await cull().catchUp(shoot.path, moves: await sort());
      expect(now().pairs, hasLength(4));
    });

    test('a folder that was being opened meanwhile is up to date', () async {
      fill(shoot, 2);
      drive().hold = Completer();
      final opening = cull().openFolder(shoot.path);
      final moves = await sort();
      final catchingUp = cull().catchUp(shoot.path, moves: moves);
      drive().hold!.complete();
      await opening;
      await catchingUp;
      for (final photo in now().pairs) {
        expect(photo.primary.existsSync(), isTrue);
      }

      // Another one that is being opened is not held up.
      final other = tempFolder();
      fill(other, 1);
      final openingOther = cull().openFolder(other.path);
      await cull().catchUp(shoot.path);
      await openingOther;
      expect(now().dir!.path, other.path);
    });
  });
}

/// A drive on which a folder can take as long to open as the test wants.
class SlowDrive extends FolderAccessService {
  SlowDrive(super.prefs);

  Completer<void>? hold;

  @override
  Future<void> restore(String path) async => hold?.future;
}
