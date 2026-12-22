import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/exporter.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/scanner.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

/// Two things that bring files into the same folder at the same time.
void main() {
  late Directory shoot;

  setUp(() => shoot = tempFolder());

  const count = 40;

  /// Photos of one camera. Those of another have the same names.
  void shootWith(String camera, Directory folder) {
    for (var i = 0; i < count; i++) {
      put(folder, 'IMG_$i.ARW', 'raw $i of $camera');
      put(folder, 'IMG_$i.JPG', 'jpg $i of $camera');
    }
  }

  /// Fails when a file is missing, or a RAW looks like a pair with the JPG of
  /// another photo.
  void expectWholePhotos(Directory folder, List<String> cameras) {
    final files = treeOf(folder)..remove(cullSessionFileName);
    expect(
      files.values,
      unorderedEquals([
        for (final camera in cameras)
          for (var i = 0; i < count; i++) ...[
            'raw $i of $camera',
            'jpg $i of $camera',
          ],
      ]),
    );
    files.forEach((name, content) {
      if (!name.startsWith('RAW/')) return;
      final jpg = name.replaceAll('RAW/', 'JPG/').replaceAll('.ARW', '.JPG');
      expect(files[jpg], content.replaceFirst('raw', 'jpg'), reason: name);
    });
  }

  Future<SortResult> sort(Directory from) => sortPhotos(
        input: from,
        output: shoot,
        onConflict: ConflictPolicy.keepBoth,
      );

  test('two cards with the same names', () async {
    final cards = [tempFolder(), tempFolder()];
    shootWith('A', cards.first);
    shootWith('B', cards.last);

    final results = await Future.wait(cards.map(sort));

    for (final result in results) {
      expect(result.failures, isEmpty);
      expect(result.photoCount, 2 * count);
    }
    expectWholePhotos(shoot, ['A', 'B']);
  });

  test('a card that is copied into a shoot while that is sorted', () async {
    final card = tempFolder();
    shootWith('A', shoot);
    shootWith('B', card);

    final results = await Future.wait([sort(shoot), sort(card)]);

    expect(results.expand((result) => result.failures), isEmpty);
    expectWholePhotos(shoot, ['A', 'B']);
  });

  test('a shoot that is sorted twice', () async {
    shootWith('A', shoot);

    final results = await Future.wait([sort(shoot), sort(shoot)]);

    expect(results.expand((result) => result.failures), isEmpty);
    // Either can be the first.
    expect(
      results.map((result) => result.photoCount),
      unorderedEquals([2 * count, 0]),
    );
    expectWholePhotos(shoot, ['A']);
  });

  test('an undo while a card is copied into the shoot', () async {
    final card = tempFolder();
    shootWith('A', shoot);
    shootWith('B', card);
    final sorted = await sort(shoot);

    final (undo, copy) = await (undoSort(sorted), sort(card)).wait;

    expect([...undo.failures, ...copy.failures], isEmpty);
    expectWholePhotos(shoot, ['A', 'B']);
  });

  test('an export into the folder that photos are sorted into', () async {
    final card = tempFolder();
    shootWith('A', card);
    final exported = tempFolder();
    shootWith('B', exported);
    final photos = await scanPhotos(exported);

    final (copy, export) = await (
      sort(card),
      exportKept(
        source: exported,
        destination: Directory(p.join(shoot.path, 'JPG')),
        pairs: photos,
        session: CullSession({
          for (final photo in photos) photo.id: CullFlag.keep,
        }),
        includeJpgs: true,
      ),
    ).wait;

    expect([...copy.failures, ...export.failures], isEmpty);
    expect(treeOf(shoot), hasLength(4 * count));
  });

  test('one that waits for its turn can be cancelled', () async {
    final card = tempFolder();
    shootWith('A', shoot);
    shootWith('B', card);

    final (first, second) = await (
      sort(shoot),
      sortPhotos(input: card, output: shoot, shouldCancel: () => true),
    ).wait;

    expect(first.photoCount, 2 * count);
    expect(second.cancelled, isTrue);
    expect(second.photoCount, 0);
    expectWholePhotos(shoot, ['A']);
  });
}
