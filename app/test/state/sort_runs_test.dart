import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/photo_names.dart';
import 'package:photo_sorter/core/sorter.dart';
import 'package:photo_sorter/state/sort_runs.dart';

import 'state_support.dart';

void main() {
  for (final moving in [true, false]) {
    for (var seed = 0; seed < 30; seed++) {
      test(
        '${moving ? 'moving' : 'copying'} in several goes adds up to what is '
        'in the folders, story $seed',
        () => _Story(seed, moving: moving).play(),
      );
    }
  }

  SortResult moved({
    int raw = 0,
    int skipped = 0,
    bool cancelled = false,
    List<String> conflicts = const [],
    List<FileFailure> failures = const [],
    List<FileMove> moves = const [],
    int? total,
  }) =>
      SortResult(
        rawCount: raw,
        jpgCount: 0,
        skipped: skipped,
        moved: true,
        outputPath: '/shoot',
        cancelled: cancelled,
        conflicts: conflicts,
        failures: failures,
        moves: moves,
        total: total ?? raw + skipped,
      );

  SortResult both(SortResult first, SortResult next) =>
      SortRuns(first, {}).followedBy(next, {}).result;

  test('edits that stayed behind do not go out of sight', () {
    const edits = FileFailure(path: '/shoot/IMG_1.xmp', reason: 'In use');
    final first = moved(raw: 1, failures: [edits], total: 2, cancelled: true);

    // Their photo has gone ahead, so that the next sort says nothing of them.
    expect(both(first, moved(raw: 1)).failures, [edits]);

    // Unless they went along with another file of the photo, or failed again.
    final went = moved(
      raw: 1,
      moves: [const FileMove(from: '/shoot/IMG_1.xmp', to: '/shoot/JPG/x')],
    );
    expect(both(first, went).failures, isEmpty);
    const again = FileFailure(path: '/shoot/IMG_1.xmp', reason: 'Still in use');
    final failed = moved(raw: 1, failures: [again]);
    expect(both(first, failed).failures, [again]);
  });

  test('decisions that were lost stay lost, but are told of once', () {
    const damaged = FileFailure(
      path: '/shoot/cull_session.json',
      reason: 'The saved decisions were damaged',
    );
    const locked = FileFailure(
      path: '/shoot/cull_session.json',
      reason: 'The decisions can’t be saved',
    );
    SortResult after(FileFailure first, List<FileFailure> next) => both(
          moved(raw: 1, failures: [first]),
          moved(raw: 1, failures: next),
        );
    expect(after(damaged, []).failures, [damaged]);
    expect(after(damaged, [locked]).failures, [damaged, locked]);
    expect(after(locked, [locked]).failures, [locked]);
  });

  test('a photo that was put back by hand and moved again returns once', () {
    const move = FileMove(from: '/shoot/IMG_1.ARW', to: '/shoot/RAW/IMG_1.ARW');
    const other = FileMove(from: '/shoot/IMG_2.ARW', to: '/shoot/RAW/IMG_2.ARW');
    final joined = both(
      moved(raw: 1, moves: [move]),
      moved(raw: 2, moves: [move, other]),
    );
    expect([for (final move in joined.moves) move.to], [move.to, other.to]);
  });

  test('photos that are gone from the folder are not still to be done', () {
    final first = moved(
      raw: 3,
      total: 5,
      failures: const [
        FileFailure(path: '/shoot/IMG_4.ARW', reason: 'In use'),
        FileFailure(path: '/shoot/IMG_5.ARW', reason: 'In use'),
      ],
    );
    final joined = both(first, moved(raw: 1));
    expect(joined.total, 4);
    expect(joined.failures, isEmpty);
    expect(joined.isComplete, isTrue);
  });
}

enum _Fate { waiting, arrived, wasThere, inTheWay, failed }

/// A folder that is sorted in several goes, each of which is stopped somewhere
/// or comes to the end. Some photos are in the way of others, some are out of
/// reach when it is their turn, and now and then a drive is pulled out.
/// Alongside, the test keeps its own books on what became of every single file.
class _Story {
  _Story(int seed, {required this.moving}) : random = Random(seed);

  final Random random;
  final bool moving;
  final shoot = tempFolder();
  late final target = moving ? shoot : tempFolder();
  final fates = <String, _Fate>{};

  bool chance(double probability) => random.nextDouble() < probability;

  String folderOf(String name) => name.endsWith('.JPG') ? 'JPG' : 'RAW';

  Future<void> play() async {
    final blocked = <Directory>[];
    for (var i = 10; i < 22; i++) {
      for (final name in [
        if (chance(0.8)) 'IMG_$i.ARW',
        if (chance(0.6)) 'IMG_$i.JPG',
        if (chance(0.3)) 'IMG_$i.xmp',
      ]) {
        put(shoot, name);
        if (isPhoto(name)) fates[name] = _Fate.waiting;
        final place = '${folderOf(name)}/$name';
        if (!isPhoto(name)) continue;
        if (chance(0.15)) {
          put(target, place, 'content of $name');
        } else if (chance(0.15)) {
          put(target, place, 'another photo');
        } else if (chance(0.1)) {
          blocked.add(Directory(p.join(target.path, place))
            ..createSync(recursive: true));
        }
      }
    }
    if (fates.isEmpty) return;
    final before = treeOf(shoot);
    final targetBefore = treeOf(target);
    final elsewhere = tempFolder();

    SortRuns? runs;
    for (var go = 0; go < 4; go++) {
      final reached = <String>{};
      var turn = 0;
      final last = chance(0.3) ? fates.length : random.nextInt(12);
      // Half a photo that is copied may get another number than its other half
      // does later, and then it comes in twice.
      final outOfReach = {
        for (final name in fates.keys)
          if (chance(0.15)) moving ? name : stemOf(name),
      };
      final pulledAt = chance(0.2) ? random.nextInt(12) : null;
      final pulled = Directory('${shoot.path}_pulled');
      final result = await sortPhotos(
        input: shoot,
        output: target,
        includeSidecars: true,
        onConflict: chance(0.4) ? ConflictPolicy.keepBoth : ConflictPolicy.skip,
        onProgress: (progress) {
          final name = progress.fileName;
          reached.add(name);
          final file = File(p.join(shoot.path, name));
          if (outOfReach.contains(moving ? name : stemOf(name)) &&
              file.existsSync()) {
            file.renameSync(p.join(elsewhere.path, name));
          }
          if (reached.length == pulledAt) shoot.renameSync(pulled.path);
        },
        shouldCancel: () => turn++ >= last,
      );
      if (pulled.existsSync()) pulled.renameSync(shoot.path);
      for (final file in elsewhere.listSync()) {
        file.renameSync(p.join(shoot.path, p.basename(file.path)));
      }
      final failed = {
        for (final failure in result.failures) p.basename(failure.path),
      }.where(isPhoto);
      final withOutcome = {...failed, ...reached};
      // The one at which a drive went may not have come to any end.
      if (result.photoCount + result.skipped + failed.length <
          withOutcome.length) {
        expect(result.stoppedReason, isNotNull);
        withOutcome.remove(reached.last);
      }
      for (final name in withOutcome) {
        _note(name, result, targetBefore);
      }
      runs = runs?.followedBy(result, reached) ?? SortRuns(result, reached);
      final all = runs.result;

      int count(_Fate fate) => fates.values.where((f) => f == fate).length;
      expect(all.photoCount, count(_Fate.arrived));
      expect(
        all.rawCount,
        fates.entries
            .where((e) => e.value == _Fate.arrived && e.key.endsWith('.ARW'))
            .length,
      );
      expect(all.alreadyThere, count(_Fate.wasThere));
      expect(
        {for (final path in all.conflicts) p.basename(path)},
        {
          for (final MapEntry(key: name, value: fate) in fates.entries)
            if (fate == _Fate.inTheWay) name,
        },
      );
      expect(
        {
          for (final failure in all.failures)
            if (isPhoto(failure.path)) p.basename(failure.path),
        },
        {
          for (final MapEntry(key: name, value: fate) in fates.entries)
            if (fate == _Fate.failed) name,
        },
      );
      expect(all.remaining, count(_Fate.failed) + count(_Fate.waiting));
      expect(all.total, fates.length);
      expect(
        runs.photosLeft,
        fates.length - (moving ? count(_Fate.arrived) : 0),
      );
      expect(all.isComplete, count(_Fate.waiting) == 0);

      // Whoever is asked to clear the way for a photo may do so.
      if (chance(0.5)) {
        for (final folder in blocked) {
          if (folder.existsSync()) folder.deleteSync();
        }
      }
    }

    if (!moving) return expect(treeOf(shoot), before);
    final undone = await undoSort(runs!.result);
    expect(undone.failures, isEmpty);
    expect(treeOf(shoot), before);
  }

  /// Looks up what became of the file [name] when it had its turn.
  void _note(String name, SortResult result, Map<String, String> thereBefore) {
    if (fates[name] == _Fate.arrived) return;
    bool isIn(Iterable<String> paths) => paths.map(p.basename).contains(name);
    final content = 'content of $name';
    final folder = folderOf(name);
    int copiesIn(Map<String, String> tree) => tree.entries
        .where((e) => p.dirname(e.key) == folder && e.value == content)
        .length;
    if (isIn(result.failures.map((failure) => failure.path))) {
      // What is at the destination stays there, whatever happens here.
      if (fates[name] != _Fate.wasThere) fates[name] = _Fate.failed;
    } else if (isIn(result.conflicts)) {
      fates[name] = _Fate.inTheWay;
    } else if (copiesIn(treeOf(target)) > copiesIn(thereBefore)) {
      fates[name] = _Fate.arrived;
    } else {
      expect(copiesIn(thereBefore), 1, reason: '$name has to be somewhere');
      fates[name] = _Fate.wasThere;
    }
  }
}
