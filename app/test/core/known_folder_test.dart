import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/known_folder.dart';
import 'package:photo_sorter/core/scanner.dart';

import 'file_helpers.dart';

void main() {
  late Directory card;

  setUp(() => card = tempFolder());

  final taken = DateTime(2026, 5, 1, 12);

  /// Puts [count] photos on the [card], all taken at the same time.
  void shoot(int count, {String camera = 'A'}) {
    for (var i = 0; i < count; i++) {
      put(card, 'IMG_${100 + i}.ARW', '$i of $camera').setLastModifiedSync(taken);
    }
  }

  Future<KnownFolder> open() async => KnownFolder.of(await scanPhotos(card));

  File photo(int i) => File(p.join(card.path, 'IMG_${100 + i}.ARW'));

  test('it is the same as long as one of its photos is', () async {
    shoot(5);
    final folder = await open();
    expect(await folder.look(), FolderFate.same);

    // Decided on elsewhere, deleted, edited and joined by others.
    for (var i = 0; i < 4; i++) {
      i.isEven
          ? photo(i).deleteSync()
          : photo(i).setLastModifiedSync(DateTime(2026, 6));
    }
    put(card, 'IMG_1.ARW');
    expect(await folder.look(), FolderFate.same);
  });

  test('it is another one when none of the photos is what it was', () async {
    shoot(5);
    final folder = await open();

    // The next card, with the same dates but other photos, or the other way.
    shoot(4, camera: 'the other camera');
    photo(4).deleteSync();
    expect(await folder.look(), FolderFate.replaced);

    shoot(5);
    expect(await folder.look(), FolderFate.same);
    for (var i = 0; i < 5; i++) {
      photo(i).setLastModifiedSync(DateTime(2026, 6));
    }
    expect(await folder.look(), FolderFate.replaced);
  });

  test('it can’t be found when none of the photos is in its place', () async {
    shoot(5);
    final folder = await open();

    final away = card.renameSync('${card.path}_away');
    expect(await folder.look(), FolderFate.notFound);
    card.createSync();
    put(card, 'IMG_1.ARW', 'has another name');
    expect(await folder.look(), FolderFate.notFound);

    // Unless somebody knows where they are now.
    String moved(String path) => p.join(away.path, p.basename(path));
    expect(await folder.look(moved), FolderFate.same);
    away.deleteSync(recursive: true);
  });

  test('a few photos are enough, from all over the shoot', () async {
    for (final count in [0, 1, 7, 8, 9, 500]) {
      shoot(count);
      final folder = await open();
      final asked = <int>[];
      await folder.look((path) {
        asked.add(int.parse(p.basenameWithoutExtension(path).substring(4)) - 100);
        return p.join(card.path, 'gone');
      });

      expect(asked, hasLength(count < 8 ? count : 8));
      expect(asked.toSet(), hasLength(asked.length));
      if (count == 0) {
        expect(await folder.look(), FolderFate.notFound);
      } else {
        // Of a card that continues where this one ends, they have to notice.
        expect(asked.first, 0);
        expect(asked.last, count - 1);
      }
    }
  });
}
