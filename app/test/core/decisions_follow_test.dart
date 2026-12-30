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

  /// Copies the photos of [card] into the shoot.
  Future<SortResult> copyIn(
    Directory card, {
    void Function(SortProgress)? onProgress,
  }) =>
      sortPhotos(
        input: card,
        output: shoot,
        onConflict: ConflictPolicy.keepBoth,
        onProgress: onProgress,
      );

  Directory inShoot(String name) => Directory(p.join(shoot.path, name));

  File sessionIn(Directory folder) =>
      File(p.join(folder.path, cullSessionFileName));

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

  test('a JPG whose RAW is gone all of a sudden', () async {
    for (final name in ['IMG_1', 'IMG_2']) {
      put(shoot, '$name.ARW', 'raw of $name');
      put(shoot, '$name.JPG', 'jpg of $name');
    }
    await decide(shoot, {
      'raw of IMG_1': CullFlag.keep,
      'raw of IMG_2': CullFlag.keep,
    });

    final result = await sortInPlace(
      onProgress: (progress) {
        if (progress.current > 1) return;
        File(p.join(shoot.path, 'IMG_2.ARW')).deleteSync();
      },
    );
    // Nor is there any reason to forget it when the other one goes later.
    File(p.join(shoot.path, 'RAW', 'IMG_1.ARW')).deleteSync();
    await undoSort(result);

    expect(await decisionsIn(shoot), {
      'jpg of IMG_1': CullFlag.keep,
      'jpg of IMG_2': CullFlag.keep,
    });
  });

  group('in a RAW/ or JPG/ that was reviewed by itself:', () {
    test('photos that are joined by those of another camera', () async {
      put(shoot, 'RAW/IMG_1.CR2', 'canon');
      await decide(inShoot('RAW'), {'canon': CullFlag.keep});
      // Its name comes first, and so it gets the id that the other one had.
      put(shoot, 'IMG_1.ARW', 'sony');

      final result = await sortInPlace();
      expect(result.failures, isEmpty);
      expect(await decisionsIn(inShoot('RAW')), {
        'canon': CullFlag.keep,
        'sony': CullFlag.undecided,
      });

      expect((await undoSort(result)).failures, isEmpty);
      expect(await decisionsIn(inShoot('RAW')), {'canon': CullFlag.keep});
    });

    test('photos that come from the main folder', () async {
      put(shoot, 'RAW/IMG_1.ARW', 'old raw');
      put(shoot, 'JPG/IMG_1.JPG', 'old jpg');
      await decide(inShoot('RAW'), {'old raw': CullFlag.keep});
      await decide(inShoot('JPG'), {'old jpg': CullFlag.keep});
      put(shoot, 'IMG_2.ARW', 'new raw');
      put(shoot, 'IMG_2.JPG', 'new jpg');
      put(shoot, 'IMG_3.JPG', 'undecided');
      await decide(shoot, {'new raw': CullFlag.skip});

      await sortInPlace();

      expect(await decisionsIn(inShoot('RAW')), {
        'old raw': CullFlag.keep,
        'new raw': CullFlag.skip,
      });
      expect(await decisionsIn(inShoot('JPG')), {
        'old jpg': CullFlag.keep,
        'new jpg': CullFlag.skip,
        'undecided': CullFlag.undecided,
      });
    });

    test('photos that go back to the main folder', () async {
      for (var i = 1; i <= 4; i++) {
        put(shoot, 'IMG_$i.ARW', 'raw $i');
        put(shoot, 'IMG_$i.JPG', 'jpg $i');
      }
      await decide(shoot, {'raw 1': CullFlag.keep});
      final result = await sortInPlace();
      await decide(inShoot('RAW'), {
        // The one that was made on both files counts.
        'raw 1': CullFlag.skip,
        'raw 2': CullFlag.skip,
        'raw 3': CullFlag.keep,
      });
      await decide(inShoot('JPG'), {
        'jpg 3': CullFlag.skip,
        'jpg 4': CullFlag.keep,
      });

      await undoSort(result);

      expect(await decisionsIn(shoot), {
        'raw 1': CullFlag.keep,
        'raw 2': CullFlag.skip,
        'raw 3': CullFlag.keep,
        'raw 4': CullFlag.keep,
      });
    });

    test('photos that share a JPG', () async {
      put(shoot, 'IMG_1.ARW', 'sony');
      put(shoot, 'IMG_1.CR3', 'canon');
      put(shoot, 'IMG_1.JPG', 'jpg');
      await decide(shoot, {'sony': CullFlag.skip});
      put(shoot, 'JPG/IMG_2.JPG', 'reviewed');
      await decide(inShoot('JPG'), {'reviewed': CullFlag.keep});

      await sortInPlace();

      expect(await decisionsIn(shoot), {
        'sony': CullFlag.skip,
        'canon': CullFlag.undecided,
        'reviewed': CullFlag.undecided,
      });
      expect(await decisionsIn(inShoot('JPG')), {
        'jpg': CullFlag.skip,
        'reviewed': CullFlag.keep,
      });
    });

    test('no file appears there otherwise', () async {
      put(shoot, 'RAW/IMG_1.CR2', 'canon');
      put(shoot, 'IMG_1.ARW', 'sony');
      await decide(shoot, {'canon': CullFlag.keep, 'sony': CullFlag.skip});

      await sortInPlace();

      expect(sessionIn(inShoot('RAW')).existsSync(), isFalse);
    });
  });

  group('a new photo with the name of a deleted one', () {
    /// A first card, of which only the first photo was kept.
    Future<void> reviewFirstCard(Directory folder, {String at = ''}) async {
      put(folder, '${at}IMG_1.ARW', 'first card, 1');
      await CullSession({
        'IMG_1': CullFlag.keep,
        'IMG_2': CullFlag.skip,
        'IMG_3': CullFlag.skip,
        'IMG_9': CullFlag.skip,
      }).save(folder);
    }

    /// The second one, whose numbers start over.
    Directory secondCard() {
      final card = tempFolder();
      for (var i = 1; i <= 3; i++) {
        put(card, 'IMG_$i.ARW', 'second card, $i');
      }
      return card;
    }

    const undecided = {
      'first card, 1': CullFlag.keep,
      'second card, 1': CullFlag.undecided,
      'second card, 2': CullFlag.undecided,
      'second card, 3': CullFlag.undecided,
    };

    test('is undecided when it was copied', () async {
      await reviewFirstCard(shoot, at: 'RAW/');
      await reviewFirstCard(inShoot('RAW'));

      final result = await copyIn(secondCard());

      expect(result.rawCount, 3);
      expect(await decisionsIn(shoot), undecided);
      expect(await decisionsIn(inShoot('RAW')), undecided);
      // What belongs to no photo here may belong to one that comes back.
      expect(
        (await CullSession.load(shoot)).flags,
        containsPair('IMG_9', CullFlag.skip),
      );
    });

    test('is undecided when it was exported', () async {
      final card = secondCard();
      for (final folder in [shoot, inShoot('RAW')]) {
        await reviewFirstCard(folder);

        await exportKept(
          source: card,
          destination: folder,
          pairs: await scanPhotos(card),
          session: CullSession({
            for (var i = 1; i <= 3; i++) 'IMG_$i': CullFlag.keep,
          }),
          includeJpgs: true,
        );

        expect(await decisionsIn(folder), undecided);
      }
    });

    test('is undecided in the shoot around the folder it was exported to',
        () async {
      await reviewFirstCard(shoot);
      final card = secondCard();

      await exportKept(
        source: card,
        destination: inShoot('RAW'),
        pairs: await scanPhotos(card),
        session: CullSession({'IMG_2': CullFlag.keep}),
        includeJpgs: true,
      );

      expect(await decisionsIn(shoot), {
        'first card, 1': CullFlag.keep,
        'second card, 2': CullFlag.undecided,
      });
    });

    test('keeps what was decided on it while others were still coming',
        () async {
      await reviewFirstCard(shoot, at: 'RAW/');
      final writer = SessionWriter(shoot);
      final flags = Map.of((await writer.load()).flags);

      await copyIn(
        secondCard(),
        onProgress: (progress) {
          if (progress.current < 3) return;
          // The person has opened the folder, and photo 2 is there already.
          flags
            ..['IMG_2'] = CullFlag.keep
            ..remove('IMG_9');
          unawaited(writer.write(flags));
        },
      );

      expect(await decisionsIn(shoot), {
        ...undecided,
        'second card, 2': CullFlag.keep,
      });
      expect((await CullSession.load(shoot)).flags, isNot(contains('IMG_9')));
    });
  });

  group('a card that was reviewed', () {
    late Directory card;

    setUp(() => card = tempFolder());

    test('is copied with its decisions', () async {
      put(card, 'IMG_1.ARW', 'raw 1');
      put(card, 'IMG_1.JPG', 'jpg 1');
      put(card, 'IMG_2.ARW', 'raw 2');
      put(card, 'IMG_2.DNG', 'converted 2');
      put(card, 'IMG_3.JPG', 'jpg 3');
      put(card, 'IMG_4.ARW', 'raw 4');
      put(shoot, 'RAW/IMG_4.ARW', 'another');
      final decisions = {
        'raw 1': CullFlag.keep,
        'converted 2': CullFlag.skip,
        'jpg 3': CullFlag.skip,
        'raw 4': CullFlag.keep,
      };
      await decide(card, decisions);
      final before = treeOf(card);

      final result = await copyIn(card);

      expect(result.failures, isEmpty);
      expect(await decisionsIn(shoot), {
        ...decisions,
        'raw 2': CullFlag.undecided,
        'another': CullFlag.undecided,
      });
      expect(treeOf(card), before);
    });

    test('decides only on photos here that nobody has decided on', () async {
      for (var i = 1; i <= 3; i++) {
        put(card, 'IMG_$i.ARW', 'photo $i');
      }
      await copyIn(card);
      await decide(shoot, {'photo 1': CullFlag.keep});
      await decide(card, {
        'photo 1': CullFlag.skip,
        'photo 2': CullFlag.skip,
      });

      final again = await copyIn(card);

      expect(again.alreadyThere, 3);
      expect(await decisionsIn(shoot), {
        'photo 1': CullFlag.keep,
        'photo 2': CullFlag.skip,
        'photo 3': CullFlag.undecided,
      });
    });

    test('has them for a JPG that arrives without its RAW, or after it',
        () async {
      put(card, 'IMG_1.ARW', 'raw 1');
      put(card, 'IMG_1.JPG', 'jpg 1');
      put(card, 'IMG_2.JPG', 'jpg 2');
      await decide(card, {'raw 1': CullFlag.keep, 'jpg 2': CullFlag.skip});
      put(shoot, 'RAW/IMG_2.ARW', 'raw 2');

      await copyIn(
        card,
        onProgress: (progress) {
          if (progress.current > 1) return;
          File(p.join(card.path, 'IMG_1.ARW')).deleteSync();
        },
      );

      expect(await decisionsIn(shoot), {
        'jpg 1': CullFlag.keep,
        'raw 2': CullFlag.skip,
      });
    });

    test('has none for photos of other cameras that share its JPG', () async {
      put(card, 'IMG_1.CR3', 'canon');
      put(card, 'IMG_1.NEF', 'nikon');
      put(card, 'IMG_1.JPG', 'jpg');
      put(shoot, 'RAW/IMG_1.ARW', 'sony');
      put(shoot, 'RAW/IMG_1.RAF', 'fuji');
      await decide(card, {'canon': CullFlag.skip});

      await copyIn(card);

      expect(await decisionsIn(shoot), {
        'canon': CullFlag.skip,
        'nikon': CullFlag.undecided,
        'sony': CullFlag.undecided,
        'fuji': CullFlag.undecided,
      });
    });

    test('has one for one photo when several share its JPG', () async {
      put(card, 'IMG_1.JPG', 'jpg 1');
      put(card, 'IMG_2.ARW', 'sony 2');
      put(card, 'IMG_2.CR3', 'canon 2');
      await decide(card, {'jpg 1': CullFlag.skip});
      put(shoot, 'RAW/IMG_1.ARW', 'sony 1');
      put(shoot, 'RAW/IMG_1.CR3', 'canon 1');
      put(shoot, 'JPG/IMG_2.JPG', 'jpg 2');
      await decide(shoot, {'jpg 2': CullFlag.skip});

      await copyIn(card);

      expect(await decisionsIn(shoot), {
        'sony 1': CullFlag.skip,
        'canon 1': CullFlag.undecided,
        'sony 2': CullFlag.skip,
        'canon 2': CullFlag.undecided,
      });
    });

    test('has those that were made while it was copied', () async {
      put(card, 'IMG_1.ARW', 'photo 1');
      put(card, 'IMG_2.ARW', 'photo 2');

      await copyIn(
        card,
        onProgress: (progress) {
          if (progress.current == 2) {
            unawaited(SessionWriter(card).write({'IMG_1': CullFlag.keep}));
          }
        },
      );

      expect(await decisionsIn(shoot), {
        'photo 1': CullFlag.keep,
        'photo 2': CullFlag.undecided,
      });
    });

    test('is only read, also when its decisions are damaged', () async {
      put(card, 'IMG_1.ARW', 'photo 1');
      put(card, 'IMG_2.ARW', 'photo 2');
      final damaged = put(
        card,
        cullSessionFileName,
        '{"IMG_1":"keep","IMG_2":"sk',
      );
      final before = treeOf(card);

      final result = await copyIn(card);

      expect(treeOf(card), before);
      expect(await decisionsIn(shoot), {
        'photo 1': CullFlag.keep,
        'photo 2': CullFlag.undecided,
      });
      expect(result.failures.single.path, damaged.path);
      expect(result.failures.single.reason, contains('1 decision was recovered'));
      expect(result.rawCount, 2);
    });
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
