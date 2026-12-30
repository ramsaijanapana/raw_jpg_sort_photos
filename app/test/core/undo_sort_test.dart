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

  test('says how many are back by then', () async {
    for (final name in ['IMG_1.ARW', 'IMG_1.JPG', 'IMG_1.xmp', 'IMG_2.JPG']) {
      put(shoot, name);
    }
    final result = await sortInPlace();

    final seen = <SortProgress>[];
    await undoSort(result, onProgress: seen.add);

    // A photo is back when all of its files are.
    expect(
      [for (final s in seen) (s.fileName, s.rawsDone, s.jpgsDone)],
      [
        ('IMG_2.JPG', 0, 0),
        ('IMG_1.ARW', 0, 1),
        ('IMG_1.JPG', 0, 1),
        ('IMG_1.xmp', 0, 1),
      ],
    );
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

  group('a photo whose old place is taken', () {
    test('stays with all its files, so that nothing gets mixed up', () async {
      for (final name in ['IMG_1', 'IMG_2']) {
        put(shoot, '$name.ARW', '$name raw');
        put(shoot, '$name.JPG', '$name jpg');
        put(shoot, '$name.xmp', '$name edits');
      }
      final result = await sortInPlace();
      // Next to the RAW of IMG_2, it would pass for its preview.
      put(shoot, 'IMG_2.JPG', 'from the next card');

      final undo = await undoSort(result);

      expect(undo.restored, 3);
      expect(treeOf(shoot), {
        'IMG_1.ARW': 'IMG_1 raw',
        'IMG_1.JPG': 'IMG_1 jpg',
        'IMG_1.xmp': 'IMG_1 edits',
        'IMG_2.JPG': 'from the next card',
        'RAW/IMG_2.ARW': 'IMG_2 raw',
        'RAW/IMG_2.xmp': 'IMG_2 edits',
        'JPG/IMG_2.JPG': 'IMG_2 jpg',
      });
      expect(
        {for (final f in undo.failures) p.basename(f.path): f.reason},
        {
          'IMG_2.JPG': 'Another file has taken its old place',
          'IMG_2.ARW': 'It belongs to IMG_2.JPG, which can’t be put back',
          'IMG_2.xmp': 'It belongs to IMG_2.JPG, which can’t be put back',
        },
      );
    });

    test('stays also when that happens during the undo', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'IMG_1.JPG', 'jpg');
      put(shoot, 'IMG_1.xmp', 'edits');
      final result = await sortInPlace();

      final undo = await undoSort(
        result,
        onProgress: (progress) {
          // The RAW is back by now.
          if (progress.fileName == 'IMG_1.JPG') {
            put(shoot, 'IMG_1.JPG', 'from the next card');
          }
        },
      );

      expect(undo.restored, 0);
      expect(undo.failures, hasLength(3));
      expect(treeOf(shoot), {
        'IMG_1.JPG': 'from the next card',
        'RAW/IMG_1.ARW': 'raw',
        'RAW/IMG_1.xmp': 'edits',
        'JPG/IMG_1.JPG': 'jpg',
      });
    });

    test('leaves behind what has lost its new place as well', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'IMG_1.JPG', 'jpg');
      final result = await sortInPlace();

      final undo = await undoSort(
        result,
        onProgress: (progress) {
          if (progress.fileName == 'IMG_1.JPG') {
            put(shoot, 'IMG_1.JPG', 'jpg from the next card');
            put(shoot, 'RAW/IMG_1.ARW', 'raw from the next card');
          }
        },
      );

      expect(undo.restored, 1);
      expect(undo.failures.single.path, p.join(shoot.path, 'JPG', 'IMG_1.JPG'));
      expect(treeOf(shoot), {
        'IMG_1.ARW': 'raw',
        'IMG_1.JPG': 'jpg from the next card',
        'RAW/IMG_1.ARW': 'raw from the next card',
        'JPG/IMG_1.JPG': 'jpg',
      });
    });

    test('is the later one of two that had it', () async {
      put(shoot, 'IMG_1.ARW', 'first card');
      final first = await sortInPlace(onConflict: ConflictPolicy.keepBoth);
      put(shoot, 'IMG_1.ARW', 'second card');
      final second = await sortInPlace(onConflict: ConflictPolicy.keepBoth);

      final undo = await undoSort(
        SortResult(
          rawCount: 2,
          jpgCount: 0,
          skipped: 0,
          moved: true,
          outputPath: shoot.path,
          moves: [...first.moves, ...second.moves],
        ),
      );

      expect(undo.restored, 1);
      expect(undo.failures, hasLength(1));
      expect(treeOf(shoot), {
        'IMG_1.ARW': 'second card',
        'RAW/IMG_1.ARW': 'first card',
      });
    });
  });

  test('the half of a photo that is left goes back alone', () async {
    put(shoot, 'IMG_1.ARW', 'raw');
    put(shoot, 'IMG_1.JPG', 'jpg');
    put(shoot, 'IMG_1.xmp', 'edits');
    final result = await sortInPlace();
    File(p.join(shoot.path, 'RAW', 'IMG_1.ARW')).deleteSync();

    final undo = await undoSort(result);

    expect(undo.restored, 2);
    expect(undo.failures.single.reason, 'The file is no longer there');
    expect(treeOf(shoot), {'IMG_1.JPG': 'jpg', 'IMG_1.xmp': 'edits'});
  });

  test('edits stay with a photo that cannot go back', () async {
    put(shoot, 'IMG_1.ARW', 'raw');
    put(shoot, 'IMG_1.JPG', 'jpg');
    put(shoot, 'IMG_1.xmp', 'edits');
    final result = await sortInPlace();
    put(shoot, 'RAW/IMG_1.ARW.xmp', 'newer edits');
    if (!lockOrSkip(File(p.join(shoot.path, 'RAW', 'IMG_1.ARW')))) return;

    final undo = await undoSort(result);

    expect(undo.restored, 1);
    expect(undo.sidecarCount, 0);
    expect(
      {for (final f in undo.failures) p.basename(f.path): f.reason},
      {
        'IMG_1.ARW': 'The file is locked',
        'IMG_1.xmp': 'It belongs to IMG_1.ARW, which can’t be put back',
      },
    );
    expect(treeOf(shoot), {
      'IMG_1.JPG': 'jpg',
      'RAW/IMG_1.ARW': 'raw',
      'RAW/IMG_1.xmp': 'edits',
      'RAW/IMG_1.ARW.xmp': 'newer edits',
    });
  });

  group('edits made since the sort', () {
    test('go back with their photos', () async {
      put(shoot, 'IMG_1.ARW');
      put(shoot, 'IMG_1.JPG');
      put(shoot, 'IMG_2.ARW');
      put(shoot, 'IMG_2.xmp', 'edits');
      final result = await sortInPlace();
      put(shoot, 'RAW/IMG_1.xmp', 'raw edits');
      put(shoot, 'JPG/IMG_1.JPG.xmp', 'jpg edits');
      put(shoot, 'RAW/IMG_2.xmp', 'changed edits');
      put(shoot, 'RAW/img_2.arw.XMP', 'more edits');

      final undo = await undoSort(result);

      expect(undo.restored, 4);
      expect(undo.sidecarCount, 3);
      expect(undo.failures, isEmpty);
      expect(treeOf(shoot), {
        'IMG_1.ARW': 'content of IMG_1.ARW',
        'IMG_1.JPG': 'content of IMG_1.JPG',
        'IMG_1.xmp': 'raw edits',
        'IMG_1.JPG.xmp': 'jpg edits',
        'IMG_2.ARW': 'content of IMG_2.ARW',
        'IMG_2.xmp': 'changed edits',
        'img_2.arw.XMP': 'more edits',
      });
      expect(hasFolder('RAW'), isFalse);
      expect(hasFolder('JPG'), isFalse);
    });

    test('get the name that their photo has again', () async {
      put(shoot, 'RAW/IMG_1.ARW', 'last week');
      put(shoot, 'IMG_1.ARW', 'today');
      final result = await sortInPlace(onConflict: ConflictPolicy.keepBoth);
      put(shoot, 'RAW/IMG_1.xmp', 'edits of last week');
      put(shoot, 'RAW/IMG_1 (1).xmp', 'edits of today');
      put(shoot, 'RAW/IMG_1 (1).ARW.xmp', 'more edits of today');

      final undo = await undoSort(result);

      expect(undo.failures, isEmpty);
      expect(treeOf(shoot), {
        'RAW/IMG_1.ARW': 'last week',
        'RAW/IMG_1.xmp': 'edits of last week',
        'IMG_1.ARW': 'today',
        'IMG_1.xmp': 'edits of today',
        'IMG_1.ARW.xmp': 'more edits of today',
      });
    });

    test('do not replace the edits that are there', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'IMG_1.xmp', 'left behind by the sort');
      final result = await sortPhotos(input: shoot, output: shoot);
      final newer = put(shoot, 'RAW/IMG_1.xmp', 'newer');

      final undo = await undoSort(result);

      expect(undo.restored, 1);
      expect(undo.sidecarCount, 0);
      expect(undo.failures.single.path, newer.path);
      expect(undo.failures.single.reason, 'Another file has taken its name');
      expect(treeOf(shoot), {
        'IMG_1.ARW': 'raw',
        'IMG_1.xmp': 'left behind by the sort',
        'RAW/IMG_1.xmp': 'newer',
      });
    });

    test('are those of the RAW, not of a JPG exported next to it', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      final result = await sortPhotos(input: shoot, output: shoot);
      put(shoot, 'RAW/IMG_1.xmp', 'edits');
      put(shoot, 'RAW/IMG_1.jpg', 'exported');

      final undo = await undoSort(result);

      expect(undo.sidecarCount, 1);
      expect(treeOf(shoot), {
        'IMG_1.ARW': 'raw',
        'IMG_1.xmp': 'edits',
        'RAW/IMG_1.jpg': 'exported',
      });
    });

    test('stay when they can also be of a photo that stays', () async {
      put(shoot, 'RAW/IMG_1.CR2', 'sorted before');
      put(shoot, 'IMG_1.DNG', 'new');
      final result = await sortInPlace();
      put(shoot, 'RAW/IMG_1.xmp', 'whose?');
      put(shoot, 'RAW/IMG_1.DNG.xmp', 'of the DNG');

      final undo = await undoSort(result);

      expect(undo.failures, isEmpty);
      expect(treeOf(shoot), {
        'RAW/IMG_1.CR2': 'sorted before',
        'RAW/IMG_1.xmp': 'whose?',
        'IMG_1.DNG': 'new',
        'IMG_1.DNG.xmp': 'of the DNG',
      });
    });
  });

  group('edits that were there before the sort', () {
    setUp(() {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'RAW/IMG_1.xmp', 'of a photo that was deleted');
    });

    test('stay where they were', () async {
      final before = treeOf(shoot);
      final result = await sortPhotos(input: shoot, output: shoot);
      expect(result.rawCount, 1);

      final undo = await undoSort(result);

      expect(undo.sidecarCount, 0);
      expect(treeOf(shoot), before);
    });

    test('unless they were changed for the photo that joined them', () async {
      final result = await sortPhotos(input: shoot, output: shoot);
      put(shoot, 'RAW/IMG_1.xmp', 'new edits')
          .setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));

      final undo = await undoSort(result);

      expect(undo.sidecarCount, 1);
      expect(treeOf(shoot), {'IMG_1.ARW': 'raw', 'IMG_1.xmp': 'new edits'});
    });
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
