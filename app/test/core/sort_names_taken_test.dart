import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

/// What a sort does when a name is already in use at the destination.
void main() {
  late Directory shoot;

  setUp(() => shoot = tempFolder());

  Future<SortResult> sortInPlace([
    ConflictPolicy onConflict = ConflictPolicy.skip,
  ]) =>
      sortPhotos(
        input: shoot,
        output: shoot,
        onConflict: onConflict,
        includeSidecars: true,
      );

  group('the same photo is already there', () {
    test('it stays where it is and counts as already there', () async {
      put(shoot, 'IMG_1.ARW', 'photo');
      put(shoot, 'RAW/IMG_1.ARW', 'photo');
      final before = treeOf(shoot);

      final result = await sortInPlace();

      expect(result.total, 1);
      expect(result.skipped, 1);
      expect(result.alreadyThere, 1);
      expect(result.conflicts, isEmpty);
      expect(result.moves, isEmpty);
      expect(treeOf(shoot), before);
    });

    test('also when its name differs in case', () async {
      put(shoot, 'img_1.arw', 'photo');
      put(shoot, 'RAW/IMG_1.ARW', 'photo');

      final result = await sortInPlace(ConflictPolicy.keepBoth);

      expect(result.alreadyThere, 1);
      expect(result.moves, isEmpty);
    });

    test('a photo that differs in the middle only is a different photo',
        () async {
      final size = 3 * 1024 * 1024;
      final frame = List.filled(size, 7);
      final next = List.of(frame)..fillRange(size ~/ 2, size ~/ 2 + 400000, 8);
      File(p.join(shoot.path, 'IMG_1.ARW')).writeAsBytesSync(next);
      Directory(p.join(shoot.path, 'RAW')).createSync();
      File(p.join(shoot.path, 'RAW', 'IMG_1.ARW')).writeAsBytesSync(frame);

      final result = await sortInPlace();

      expect(result.alreadyThere, 0);
      expect(result.conflicts, hasLength(1));
    });

    test('one that was edited since is not taken for it', () async {
      final out = tempFolder();
      final photo = put(shoot, 'IMG_1.DNG', '0' * 1024 * 1024)
        ..setLastModifiedSync(DateTime(2024, 5));
      await sortPhotos(input: shoot, output: out);
      // Some programs write a rating into the photo, which keeps its size.
      photo.writeAsStringSync(
        photo.readAsStringSync().replaceRange(100000, 100001, '5'),
      );

      final result = await sortPhotos(input: shoot, output: out);

      expect(result.alreadyThere, 0);
      expect(result.conflicts, [photo.path]);
    });

    test('the missing half of a photo joins it', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'IMG_1.JPG', 'jpg');
      put(shoot, 'RAW/IMG_1.ARW', 'raw');

      final result = await sortInPlace();

      expect(result.alreadyThere, 1);
      expect(result.jpgCount, 1);
      expect(treeOf(shoot), {
        'IMG_1.ARW': 'raw',
        'RAW/IMG_1.ARW': 'raw',
        'JPG/IMG_1.JPG': 'jpg',
      });
    });
  });

  group('a different photo has the name', () {
    test('skip leaves the new one in place and lists it', () async {
      final ours = put(shoot, 'IMG_1.ARW', 'today');
      put(shoot, 'RAW/IMG_1.ARW', 'last week');
      final before = treeOf(shoot);

      final result = await sortInPlace();

      expect(result.skipped, 1);
      expect(result.alreadyThere, 0);
      expect(result.conflicts, [ours.path]);
      expect(treeOf(shoot), before);
    });

    test('skip keeps a RAW and its JPG together', () async {
      put(shoot, 'IMG_1.ARW', 'today raw');
      put(shoot, 'IMG_1.JPG', 'today jpg');
      put(shoot, 'IMG_1.xmp', 'today edits');
      put(shoot, 'RAW/IMG_1.ARW', 'last week');
      final before = treeOf(shoot);

      final result = await sortInPlace();

      // Moving the JPG alone would show it as the preview of last week's RAW.
      expect(treeOf(shoot), before);
      expect(result.conflicts.map(p.basename), ['IMG_1.ARW', 'IMG_1.JPG']);
      expect(result.sidecarCount, 0);
    });

    test('keep both brings the new one in under a number', () async {
      put(shoot, 'IMG_1.ARW', 'today');
      put(shoot, 'RAW/IMG_1.ARW', 'last week');

      final result = await sortInPlace(ConflictPolicy.keepBoth);

      expect(result.rawCount, 1);
      expect(result.renamed, 1);
      expect(result.skipped, 0);
      expect(treeOf(shoot), {
        'RAW/IMG_1.ARW': 'last week',
        'RAW/IMG_1 (1).ARW': 'today',
      });
    });

    test('RAW, JPG and edits get the same number', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'IMG_1.JPG', 'jpg');
      put(shoot, 'IMG_1.xmp', 'edits');
      put(shoot, 'IMG_1.ARW.xmp', 'more edits');
      put(shoot, 'RAW/IMG_1.ARW', 'other');
      put(shoot, 'RAW/IMG_1 (1).ARW', 'another');
      put(shoot, 'JPG/IMG_1 (2).JPG', 'and another');

      final result = await sortInPlace(ConflictPolicy.keepBoth);

      expect(result.photoCount, 2);
      expect(result.renamed, 2);
      expect(result.sidecarCount, 2);
      expect(treeOf(shoot), {
        'RAW/IMG_1.ARW': 'other',
        'RAW/IMG_1 (1).ARW': 'another',
        'JPG/IMG_1 (2).JPG': 'and another',
        'RAW/IMG_1 (3).ARW': 'raw',
        'RAW/IMG_1 (3).xmp': 'edits',
        'RAW/IMG_1 (3).ARW.xmp': 'more edits',
        'JPG/IMG_1 (3).JPG': 'jpg',
      });
    });

    test('edits that belong to another photo count as a taken name', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'IMG_1.xmp', 'edits');
      put(shoot, 'RAW/IMG_1.xmp', 'edits of a photo that was deleted');

      await sortInPlace(ConflictPolicy.keepBoth);

      expect(treeOf(shoot), {
        'RAW/IMG_1.xmp': 'edits of a photo that was deleted',
        'RAW/IMG_1 (1).ARW': 'raw',
        'RAW/IMG_1 (1).xmp': 'edits',
      });
    });

    test('a name that differs only in case is taken', () async {
      put(shoot, 'img_1.arw', 'today');
      put(shoot, 'RAW/IMG_1.ARW', 'last week');

      final result = await sortInPlace(ConflictPolicy.keepBoth);

      expect(result.renamed, 1);
      expect(treeOf(shoot), {
        'RAW/IMG_1.ARW': 'last week',
        'RAW/img_1 (1).arw': 'today',
      });
    });

    test('a folder or a broken link with the name is not touched', () async {
      put(shoot, 'IMG_1.ARW', 'one');
      put(shoot, 'IMG_2.ARW', 'two');
      Directory(p.join(shoot.path, 'RAW', 'IMG_1.ARW'))
          .createSync(recursive: true);
      if (linkOrSkip(p.join(shoot.path, 'RAW', 'IMG_2.ARW'), 'gone') == null) {
        return;
      }

      final result = await sortInPlace(ConflictPolicy.keepBoth);

      expect(result.renamed, 2);
      expect(treeOf(shoot), {
        'RAW/IMG_1 (1).ARW': 'one',
        'RAW/IMG_2 (1).ARW': 'two',
        'RAW/IMG_2.ARW': '-> gone',
      });
    });

    test('a photo that another program brings in meanwhile is not replaced',
        () async {
      for (var i = 1; i <= 3; i++) {
        put(shoot, 'IMG_$i.ARW', 'ours $i');
      }

      final result = await sortPhotos(
        input: shoot,
        output: shoot,
        onProgress: (progress) {
          if (progress.fileName == 'IMG_1.ARW') {
            put(shoot, 'RAW/IMG_2.ARW', 'theirs');
          }
        },
      );

      expect(result.rawCount, 2);
      expect(result.failures.single.path, p.join(shoot.path, 'IMG_2.ARW'));
      expect(result.failures.single.reason, 'Another file has taken its name');
      expect(treeOf(shoot), {
        'RAW/IMG_1.ARW': 'ours 1',
        'IMG_2.ARW': 'ours 2',
        'RAW/IMG_2.ARW': 'theirs',
        'RAW/IMG_3.ARW': 'ours 3',
      });
    });

    for (final (:how, :taken) in [
      for (final how in ['moved', 'copied'])
        for (final taken in ['RAW/IMG_2.ARW', 'JPG/IMG_2.JPG', 'RAW/IMG_2.xmp'])
          (how: how, taken: taken),
    ]) {
      test('$taken does not become a part of the photo that is $how', () async {
        final out = how == 'moved' ? shoot : tempFolder();
        final mine = {
          for (final name in ['IMG_1', 'IMG_2', 'IMG_3']) ...{
            '$name.ARW': 'our raw of $name',
            '$name.JPG': 'our jpg of $name',
            '$name.xmp': 'our edits of $name',
          },
        }..forEach((name, content) => put(shoot, name, content));

        final result = await sortPhotos(
          input: shoot,
          output: out,
          includeSidecars: true,
          onProgress: (progress) {
            // As late as possible: the RAW is there when the JPG comes in.
            final last = taken.endsWith('.ARW') ? 'IMG_2.ARW' : 'IMG_2.JPG';
            if (progress.fileName == last) put(out, taken, 'theirs');
          },
        );

        final displaced = p.basename(taken);
        expect(
          {for (final f in result.failures) p.basename(f.path): f.reason},
          {
            for (final name in ['IMG_2.ARW', 'IMG_2.JPG'])
              name: 'It belongs to $displaced, whose name another file has '
                  'taken',
            displaced: 'Another file has taken its name',
          },
        );
        expect(
          (result.rawCount, result.jpgCount, result.sidecarCount),
          (2, 2, 2),
        );
        expect(result.moves, hasLength(how == 'moved' ? 6 : 0));
        expect(treeOf(out), {
          for (final name in ['IMG_1', 'IMG_3']) ...{
            'RAW/$name.ARW': mine['$name.ARW'],
            'JPG/$name.JPG': mine['$name.JPG'],
            'RAW/$name.xmp': mine['$name.xmp'],
          },
          taken: 'theirs',
          if (how == 'moved')
            for (final name in ['IMG_2.ARW', 'IMG_2.JPG', 'IMG_2.xmp'])
              name: mine[name],
        });
      });
    }

    test('a file that cannot go back counts as sorted', () async {
      put(shoot, 'IMG_1.ARW', 'raw');
      put(shoot, 'IMG_1.JPG', 'jpg');

      final result = await sortPhotos(
        input: shoot,
        output: shoot,
        onProgress: (progress) {
          if (progress.fileName == 'IMG_1.JPG') {
            put(shoot, 'JPG/IMG_1.JPG', 'their jpg');
            put(shoot, 'IMG_1.ARW', 'their raw');
          }
        },
      );

      expect(result.moves.single.to, p.join(shoot.path, 'RAW', 'IMG_1.ARW'));
      expect(result.failures.single.path, p.join(shoot.path, 'IMG_1.JPG'));
      expect(treeOf(shoot), {
        'RAW/IMG_1.ARW': 'raw',
        'IMG_1.JPG': 'jpg',
        'IMG_1.ARW': 'their raw',
        'JPG/IMG_1.JPG': 'their jpg',
      });
    });

    // Only the drive knows about these. On Windows, the second one can be a
    // short form of a longer name.
    for (final name in ['É.ARW', 'IMG_00~1.ARW']) {
      test('a file that answers to $name is not overwritten', () async {
        put(shoot, name, 'ours');

        final result = await sortPhotos(
          input: shoot,
          output: shoot,
          onProgress: (_) => put(shoot, 'RAW/$name', 'theirs'),
        );

        expect(result.conflicts, hasLength(1));
        expect(treeOf(shoot), {name: 'ours', 'RAW/$name': 'theirs'});
      });
    }
  });

  group('copying again', () {
    late Directory out;

    setUp(() {
      out = tempFolder();
      put(shoot, 'IMG_1.ARW', 'raw 1');
      put(shoot, 'IMG_1.JPG', 'jpg 1');
      put(shoot, 'IMG_2.ARW', 'raw 2');
      put(out, 'RAW/IMG_1.ARW', 'other');
    });

    Future<SortResult> copy() => sortPhotos(
          input: shoot,
          output: out,
          onConflict: ConflictPolicy.keepBoth,
        );

    test('finds the photos that came in under a number', () async {
      final first = await copy();
      final after = treeOf(out);
      expect(first.photoCount, 3);
      expect(after.keys, contains('RAW/IMG_1 (1).ARW'));

      final second = await copy();

      expect(second.photoCount, 0);
      expect(second.alreadyThere, 3);
      expect(treeOf(out), after);
    });

    test('finds them behind a gap in the numbers, too', () async {
      put(out, 'RAW/IMG_1 (1).ARW', 'soon deleted');
      await copy();
      expect(treeOf(out)['RAW/IMG_1 (2).ARW'], 'raw 1');
      File(p.join(out.path, 'RAW', 'IMG_1 (1).ARW')).deleteSync();
      File(p.join(out.path, 'RAW', 'IMG_1.ARW')).deleteSync();
      final after = treeOf(out);

      final second = await copy();

      expect(second.alreadyThere, 3);
      expect(treeOf(out), after);
    });

    test('finds the whole photo rather than half of it under a lower number',
        () async {
      put(out, 'RAW/IMG_1 (1).ARW', 'soon the same');
      await copy();
      expect(treeOf(out)['RAW/IMG_1 (2).ARW'], 'raw 1');
      put(out, 'RAW/IMG_1 (1).ARW', 'raw 1');
      final after = treeOf(out);

      final second = await copy();

      expect(second.alreadyThere, 3);
      expect(treeOf(out), after);
    });

    test('brings in what an interrupted run left out', () async {
      var photos = 0;
      final first = await sortPhotos(
        input: shoot,
        output: out,
        onConflict: ConflictPolicy.keepBoth,
        shouldCancel: () => photos++ > 0,
      );
      expect(first.cancelled, isTrue);

      final second = await copy();

      expect(second.failures, isEmpty);
      expect(treeOf(out), {
        'RAW/IMG_1.ARW': 'other',
        'RAW/IMG_1 (1).ARW': 'raw 1',
        'JPG/IMG_1 (1).JPG': 'jpg 1',
        'RAW/IMG_2.ARW': 'raw 2',
      });
    });
  });
}
