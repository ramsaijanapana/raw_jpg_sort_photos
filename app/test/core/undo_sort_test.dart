import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

void main() {
  late Directory shoot;

  setUp(() => shoot = tempFolder());

  Future<SortResult> sortInPlace({
    ConflictPolicy onConflict = ConflictPolicy.skip,
    bool Function()? shouldCancel,
  }) =>
      sortPhotos(
        input: shoot,
        output: shoot,
        includeSidecars: true,
        onConflict: onConflict,
        shouldCancel: shouldCancel,
      );

  bool hasFolder(String name) =>
      Directory(p.join(shoot.path, name)).existsSync();

  test('puts everything back and removes the empty folders', () async {
    put(shoot, 'IMG_1.ARW');
    put(shoot, 'IMG_1.JPG');
    put(shoot, 'IMG_1.xmp');
    put(shoot, 'notes.txt');
    final before = treeOf(shoot);
    final result = await sortInPlace();
    expect(result.canUndo, isTrue);

    final seen = <SortProgress>[];
    final undo = await undoSort(result, onProgress: seen.add);

    expect(undo.restored, 3);
    expect(undo.failures, isEmpty);
    expect(treeOf(shoot), before);
    expect(hasFolder('RAW'), isFalse);
    expect(hasFolder('JPG'), isFalse);
    expect(seen.map((s) => '${s.current}/${s.total}'), ['1/3', '2/3', '3/3']);
  });

  test('a numbered photo gets its own name back', () async {
    put(shoot, 'IMG_1.ARW', 'today');
    put(shoot, 'IMG_1.JPG', 'today jpg');
    put(shoot, 'RAW/IMG_1.ARW', 'last week');
    final before = treeOf(shoot);

    await undoSort(await sortInPlace(onConflict: ConflictPolicy.keepBoth));

    expect(treeOf(shoot), before);
  });

  test('never replaces what has taken the old place', () async {
    put(shoot, 'IMG_1.ARW', 'one');
    put(shoot, 'IMG_2.ARW', 'two');
    put(shoot, 'IMG_3.ARW', 'three');
    final result = await sortInPlace();
    put(shoot, 'IMG_2.ARW', 'from the next card');

    final undo = await undoSort(result);

    expect(undo.restored, 2);
    expect(undo.failures.single.path, p.join(shoot.path, 'RAW', 'IMG_2.ARW'));
    expect(treeOf(shoot), {
      'IMG_1.ARW': 'one',
      'IMG_2.ARW': 'from the next card',
      'IMG_3.ARW': 'three',
      'RAW/IMG_2.ARW': 'two',
    });
  });

  test('carries on past a file that is gone', () async {
    put(shoot, 'IMG_1.ARW', 'one');
    put(shoot, 'IMG_2.ARW', 'two');
    put(shoot, 'IMG_3.ARW', 'three');
    final result = await sortInPlace();
    File(p.join(shoot.path, 'RAW', 'IMG_2.ARW')).deleteSync();

    final undo = await undoSort(result);

    expect(undo.restored, 2);
    expect(undo.failures.single.reason, 'The file is no longer there');
    expect(treeOf(shoot), {'IMG_1.ARW': 'one', 'IMG_3.ARW': 'three'});
  });

  test('leaves folders that hold anything else', () async {
    put(shoot, 'IMG_1.ARW', 'one');
    put(shoot, 'RAW/IMG_0.ARW', 'zero');
    final before = treeOf(shoot);

    await undoSort(await sortInPlace());

    expect(treeOf(shoot), before);
  });

  test('takes back a sort that was stopped halfway', () async {
    for (var i = 1; i <= 5; i++) {
      put(shoot, 'IMG_$i.ARW');
    }
    final before = treeOf(shoot);
    var checks = 0;
    final result = await sortInPlace(shouldCancel: () => ++checks > 3);
    expect(result.cancelled, isTrue);
    expect(result.moves, hasLength(3));

    final undo = await undoSort(result);

    expect(undo.restored, 3);
    expect(treeOf(shoot), before);
  });

  test('reports every file when the folder is gone', () async {
    for (var i = 1; i <= 5; i++) {
      put(shoot, 'IMG_$i.ARW');
    }
    final result = await sortInPlace();
    shoot.renameSync('${shoot.path}-away');

    final undo = await undoSort(result);
    Directory('${shoot.path}-away').renameSync(shoot.path);

    expect(undo.restored, 0);
    expect(undo.failures, hasLength(5));
    expect(treeOf(shoot), hasLength(5));
  });

  test('a copy has nothing to take back', () async {
    final out = tempFolder();
    put(shoot, 'IMG_1.ARW');
    final result = await sortPhotos(input: shoot, output: out);
    expect(result.canUndo, isFalse);

    expect((await undoSort(result)).restored, 0);

    expect(treeOf(out), hasLength(1));
  });
}
