import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/exporter.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/scanner.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

/// Decisions stay with their photos, wherever those are moved and whatever
/// joins them.
void main() {
  late Directory shoot;

  setUp(() => shoot = tempFolder());

  /// Decides on photos given by the content of their main file.
  Future<void> decide(Directory folder, Map<String, CullFlag> decisions) async {
    final flags = {
      for (final photo in await scanPhotos(folder))
        photo.id: ?decisions[photo.primary.readAsStringSync()],
    };
    expect(flags, hasLength(decisions.length));
    await CullSession(flags).save(folder);
  }

  /// The decision on every photo, by the content of its main file.
  Future<Map<String, CullFlag>> decisionsIn(Directory folder) async {
    final session = await CullSession.load(folder);
    return {
      for (final photo in await scanPhotos(folder))
        photo.primary.readAsStringSync(): session.flagFor(photo.id),
    };
  }

  Future<SortResult> sortInPlace({
    void Function(SortProgress)? onProgress,
    bool Function()? shouldCancel,
  }) =>
      sortPhotos(
        input: shoot,
        output: shoot,
        onConflict: ConflictPolicy.keepBoth,
        onProgress: onProgress,
        shouldCancel: shouldCancel,
      );

  test('two RAW files of one name, through a sort and back', () async {
    put(shoot, 'IMG_1.CR2', 'camera');
    put(shoot, 'IMG_1.DNG', 'converted');
    put(shoot, 'IMG_1.JPG', 'jpg');
    final decisions = {'camera': CullFlag.skip, 'converted': CullFlag.keep};
    await decide(shoot, decisions);

    final result = await sortInPlace();
    expect(result.failures, isEmpty);
    expect(await decisionsIn(shoot), decisions);

    await undoSort(result);
    expect(await decisionsIn(shoot), decisions);
  });

  test('a photo that gets a number', () async {
    put(shoot, 'RAW/IMG_1.ARW', 'first card');
    put(shoot, 'IMG_1.ARW', 'second card');
    put(shoot, 'IMG_2.ARW', 'undecided');
    await decide(shoot, {
      'first card': CullFlag.skip,
      'second card': CullFlag.keep,
    });

    final result = await sortInPlace();
    final decisions = {
      'first card': CullFlag.skip,
      'second card': CullFlag.keep,
      'undecided': CullFlag.undecided,
    };
    expect(result.renamed, 1);
    expect(await decisionsIn(shoot), decisions);

    await undoSort(result);
    expect(await decisionsIn(shoot), decisions);
  });

  test('a photo whose name goes to another one', () async {
    put(shoot, 'RAW/IMG_1.CR2', 'older');
    put(shoot, 'IMG_1.ARW', 'newer');
    await decide(shoot, {'older': CullFlag.keep});

    await sortInPlace();

    expect(await decisionsIn(shoot), {
      'older': CullFlag.keep,
      'newer': CullFlag.undecided,
    });
  });

  test('a photo does not take over what a deleted one left behind', () async {
    put(shoot, 'RAW/IMG_1.ARW', 'first card');
    put(shoot, 'IMG_1.ARW', 'second card');
    await CullSession({'IMG_1 (1)': CullFlag.skip}).save(shoot);

    await sortInPlace();

    expect(await decisionsIn(shoot), {
      'first card': CullFlag.undecided,
      'second card': CullFlag.undecided,
    });
  });

  test('photos that a stopped sort did not get to', () async {
    for (final name in ['IMG_1', 'IMG_2']) {
      put(shoot, 'RAW/$name.ARW', '$name first');
      put(shoot, '$name.ARW', '$name second');
    }
    final decisions = {
      'IMG_1 first': CullFlag.skip,
      'IMG_1 second': CullFlag.keep,
      'IMG_2 first': CullFlag.skip,
      'IMG_2 second': CullFlag.keep,
    };
    await decide(shoot, decisions);
    var photos = 0;

    final result = await sortInPlace(shouldCancel: () => photos++ > 0);

    expect(result.moves, hasLength(1));
    expect(await decisionsIn(shoot), decisions);
  });

  test('decisions made while the sort runs', () async {
    put(shoot, 'RAW/IMG_1.ARW', 'first card');
    put(shoot, 'IMG_1.ARW', 'second card');
    put(shoot, 'IMG_2.ARW', 'other');

    await sortInPlace(
      onProgress: (progress) {
        if (progress.current == 2) {
          unawaited(
            SessionWriter(shoot).write({'IMG_1.ARW': CullFlag.keep}),
          );
        }
      },
    );

    expect((await decisionsIn(shoot))['second card'], CullFlag.keep);
  });

  for (final (name, copyInto) in [
    (
      'copied',
      (Directory to) => sortPhotos(input: shoot, output: to),
    ),
    (
      'exported',
      (Directory to) async => exportKept(
            source: shoot,
            destination: to,
            pairs: await scanPhotos(shoot),
            session: CullSession({'IMG_1': CullFlag.keep}),
            includeJpgs: true,
          ),
    ),
  ]) {
    test('photos in a folder that others are $name into', () async {
      final other = tempFolder();
      put(other, name == 'copied' ? 'RAW/IMG_1.CR2' : 'IMG_1.CR2', 'there');
      await decide(other, {'there': CullFlag.skip});
      put(shoot, 'IMG_1.ARW', 'new');

      await copyInto(other);

      expect(await decisionsIn(other), {
        'there': CullFlag.skip,
        'new': CullFlag.undecided,
      });
    });
  }

  for (final name in ['RAW', 'JPG']) {
    test('photos in a shoot that others are exported into its $name/',
        () async {
      final other = tempFolder();
      put(other, 'IMG_1.ARW', 'there');
      await decide(other, {'there': CullFlag.skip});
      put(shoot, 'IMG_1.ARW', 'new');

      await exportKept(
        source: shoot,
        destination: Directory(p.join(other.path, name)),
        pairs: await scanPhotos(shoot),
        session: CullSession({'IMG_1': CullFlag.keep}),
        includeJpgs: true,
      );

      expect(await decisionsIn(other), {
        'there': CullFlag.skip,
        'new': CullFlag.undecided,
      });
    });
  }

  test('a file with nothing to change is left as it is', () async {
    // The way the older Python app writes it.
    const session = '{\n  "IMG_1": "keep"\n}';
    put(shoot, cullSessionFileName, session);
    put(shoot, 'IMG_1.ARW');
    put(shoot, 'IMG_2.CR2');
    put(shoot, 'IMG_2.DNG');

    await sortInPlace();

    expect(treeOf(shoot)[cullSessionFileName], session);
  });

  test('no file appears where nothing was decided', () async {
    put(shoot, 'IMG_1.CR2');
    put(shoot, 'IMG_1.DNG');

    await undoSort(await sortInPlace());

    expect(treeOf(shoot).keys, unorderedEquals(['IMG_1.CR2', 'IMG_1.DNG']));
  });

  test('trouble with the decisions is reported, the sort still counts',
      () async {
    put(shoot, 'IMG_1.CR2', 'camera');
    put(shoot, 'IMG_1.DNG', 'converted');
    put(shoot, cullSessionFileName, '{"IMG_1.DNG":"keep","IMG_1":"sk');

    final result = await sortInPlace();

    expect(result.rawCount, 2);
    expect(result.moves, hasLength(2));
    expect(result.failures.single.path, p.join(shoot.path, cullSessionFileName));
    expect(result.failures.single.reason, contains('1 decision was recovered'));
    expect((await decisionsIn(shoot))['converted'], CullFlag.keep);
  });

  test('decisions that cannot be read are reported and left alone', () async {
    put(shoot, 'IMG_1.CR2', 'camera');
    put(shoot, 'IMG_1.DNG', 'converted');
    Directory(p.join(shoot.path, cullSessionFileName)).createSync();

    final result = await sortInPlace();

    expect(result.rawCount, 2);
    expect(result.failures.map((f) => p.basename(f.path)), [
      cullSessionFileName,
    ]);
    expect((await undoSort(result)).restored, 2);
  });
}
