import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/scanner.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = tempFolder());

  Future<File> createFile(String path, [String content = 'x']) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
    return f;
  }

  group('scanRaws', () {
    test('finds RAW files in root folder', () async {
      await createFile(p.join(tmp.path, 'photo1.ARW'));
      await createFile(p.join(tmp.path, 'photo2.NEF'));
      await createFile(p.join(tmp.path, 'photo3.jpg')); // not RAW
      await createFile(p.join(tmp.path, 'notes.txt'));   // not RAW

      final raws = await scanRaws(tmp);
      expect(raws.length, 2);
      expect(raws.map((f) => p.basename(f.path)), containsAll(['photo1.ARW', 'photo2.NEF']));
    });

    test('also finds RAW files in RAW/ subdirectory', () async {
      await createFile(p.join(tmp.path, 'root.cr2'));
      await createFile(p.join(tmp.path, 'RAW', 'sub.arw'));
      await createFile(p.join(tmp.path, 'RAW', 'sub2.dng'));

      final raws = await scanRaws(tmp);
      expect(raws.length, 3);
      final names = raws.map((f) => p.basename(f.path)).toList();
      expect(names, containsAll(['root.cr2', 'sub.arw', 'sub2.dng']));
    });

    test('results are sorted by file name', () async {
      await createFile(p.join(tmp.path, 'z_photo.arw'));
      await createFile(p.join(tmp.path, 'a_photo.arw'));
      await createFile(p.join(tmp.path, 'm_photo.nef'));

      final raws = await scanRaws(tmp);
      final names = raws.map((f) => p.basename(f.path)).toList();
      expect(names, equals(['a_photo.arw', 'm_photo.nef', 'z_photo.arw']));
    });

    test('returns empty list when no RAW files exist', () async {
      await createFile(p.join(tmp.path, 'photo.jpg'));
      await createFile(p.join(tmp.path, 'notes.txt'));

      final raws = await scanRaws(tmp);
      expect(raws, isEmpty);
    });

    test('returns empty list for empty directory', () async {
      final raws = await scanRaws(tmp);
      expect(raws, isEmpty);
    });

    test('skips RAW/ subdir if it does not exist', () async {
      await createFile(p.join(tmp.path, 'photo.arw'));
      // No RAW/ subdir

      final raws = await scanRaws(tmp);
      expect(raws.length, 1);
    });

    test('all supported raw extensions are recognized', () async {
      const exts = ['.arw', '.cr2', '.cr3', '.nef', '.raf', '.orf', '.dng', '.rw2', '.pef', '.srw'];
      for (final ext in exts) {
        await createFile(p.join(tmp.path, 'photo$ext'));
      }

      final raws = await scanRaws(tmp);
      expect(raws.length, exts.length);
    });
  });

  group('scanPairs', () {
    test('pairs RAW with companion JPG in root folder', () async {
      await createFile(p.join(tmp.path, 'DSC0001.arw'));
      await createFile(p.join(tmp.path, 'DSC0001.jpg'));

      final pairs = await scanPairs(tmp);
      expect(pairs.length, 1);
      expect(pairs[0].stem, 'DSC0001');
      expect(pairs[0].jpg, isNotNull);
      expect(p.basename(pairs[0].jpg!.path), 'DSC0001.jpg');
    });

    test('finds JPG in JPG/ subdirectory', () async {
      await createFile(p.join(tmp.path, 'DSC0002.arw'));
      await createFile(p.join(tmp.path, 'JPG', 'DSC0002.jpg'));

      final pairs = await scanPairs(tmp);
      expect(pairs.length, 1);
      expect(pairs[0].jpg, isNotNull);
      expect(p.basename(pairs[0].jpg!.path), 'DSC0002.jpg');
    });

    test('raw-only pair has null jpg', () async {
      await createFile(p.join(tmp.path, 'DSC0003.nef'));
      // No JPG companion

      final pairs = await scanPairs(tmp);
      expect(pairs.length, 1);
      expect(pairs[0].stem, 'DSC0003');
      expect(pairs[0].jpg, isNull);
    });

    test('finds JPG with .JPG uppercase extension', () async {
      await createFile(p.join(tmp.path, 'IMG_001.cr2'));
      await createFile(p.join(tmp.path, 'IMG_001.JPG'));

      final pairs = await scanPairs(tmp);
      expect(pairs.length, 1);
      expect(pairs[0].jpg, isNotNull);
      expect(p.basename(pairs[0].jpg!.path), 'IMG_001.JPG');
    });

    test('finds JPG with .jpeg extension', () async {
      await createFile(p.join(tmp.path, 'IMG_002.dng'));
      await createFile(p.join(tmp.path, 'IMG_002.jpeg'));

      final pairs = await scanPairs(tmp);
      expect(pairs.length, 1);
      expect(pairs[0].jpg, isNotNull);
    });

    test('finds JPG with .JPEG uppercase extension', () async {
      await createFile(p.join(tmp.path, 'IMG_003.raf'));
      await createFile(p.join(tmp.path, 'IMG_003.JPEG'));

      final pairs = await scanPairs(tmp);
      expect(pairs.length, 1);
      expect(pairs[0].jpg, isNotNull);
    });

    test('multiple raws each paired correctly', () async {
      await createFile(p.join(tmp.path, 'A.arw'));
      await createFile(p.join(tmp.path, 'A.jpg'));
      await createFile(p.join(tmp.path, 'B.nef'));
      // B has no jpg

      final pairs = await scanPairs(tmp);
      expect(pairs.length, 2);

      final pairA = pairs.firstWhere((pp) => pp.stem == 'A');
      expect(pairA.jpg, isNotNull);

      final pairB = pairs.firstWhere((pp) => pp.stem == 'B');
      expect(pairB.jpg, isNull);
    });

    test('pairs are sorted by stem name', () async {
      await createFile(p.join(tmp.path, 'Z.arw'));
      await createFile(p.join(tmp.path, 'A.nef'));

      final pairs = await scanPairs(tmp);
      expect(pairs[0].stem, 'A');
      expect(pairs[1].stem, 'Z');
    });

    test('returns empty list when no RAW files', () async {
      await createFile(p.join(tmp.path, 'photo.jpg'));

      final pairs = await scanPairs(tmp);
      expect(pairs, isEmpty);
    });

    test('PhotoPair exposes correct types', () async {
      await createFile(p.join(tmp.path, 'test.cr2'));

      final pairs = await scanPairs(tmp);
      expect(pairs[0], isA<PhotoPair>());
      expect(pairs[0].raw, isA<File>());
      expect(pairs[0].stem, isA<String>());
    });
  });

  group('scanPhotos', () {
    /// One line per photo: its id, then its files relative to the folder.
    Future<List<String>> scan() async {
      String at(File? file) => file == null
          ? '-'
          : p.split(p.relative(file.path, from: tmp.path)).join('/');
      return [
        for (final photo in await scanPhotos(tmp))
          [
            '${photo.id}:',
            at(photo.raw),
            at(photo.jpg),
            ...[for (final xmp in photo.sidecars) '+${at(xmp)}']..sort(),
          ].join(' '),
      ];
    }

    void putAll(List<String> names) {
      for (final name in names) {
        put(tmp, name);
      }
    }

    group('pairing', () {
      test('JPGs without a RAW are photos too', () async {
        putAll(['A.ARW', 'A.JPG', 'B.JPG', 'JPG/C.JPG']);

        expect(await scan(), ['A: A.ARW A.JPG', 'B: - B.JPG', 'C: - JPG/C.JPG']);
      });

      test('does not care about case', () async {
        putAll(['IMG_1.ARW', 'img_1.jpg', 'RAW/B.arw', 'JPG/b.JPEG']);

        expect(await scan(), ['B: RAW/B.arw JPG/b.JPEG', 'IMG_1: IMG_1.ARW img_1.jpg']);
      });

      test('a RAW prefers the JPG of its own place', () async {
        putAll(['A.ARW', 'A.JPG', 'RAW/A.ARW', 'JPG/A.JPG']);

        expect(await scan(), ['A: RAW/A.ARW JPG/A.JPG', 'A.ARW: A.ARW A.JPG']);
      });

      test('a RAW takes a JPG from the other place when it is free', () async {
        putAll(['A.ARW', 'JPG/A.JPG', 'RAW/B.ARW', 'B.JPG']);

        expect(await scan(), ['A: A.ARW JPG/A.JPG', 'B: RAW/B.ARW B.JPG']);
      });

      test('but not the JPG of another RAW', () async {
        putAll(['A.ARW', 'RAW/A.ARW', 'JPG/A.JPG', 'B.ARW', 'B.JPG', 'RAW/B.ARW']);

        expect(await scan(), [
          'A: RAW/A.ARW JPG/A.JPG',
          'A.ARW: A.ARW -',
          'B: RAW/B.ARW -',
          'B.ARW: B.ARW B.JPG',
        ]);
      });

      test('two RAW files of one name share the JPG', () async {
        putAll(['A.DNG', 'A.CR2', 'A.JPG']);

        expect(await scan(), ['A: A.CR2 A.JPG', 'A.DNG: A.DNG A.JPG']);
      });

      test('a second JPG of the same name is a photo of its own', () async {
        putAll(['A.ARW', 'A.JPG', 'A.jpeg', 'JPG/A.JPG']);

        expect(await scan(), [
          'A: - JPG/A.JPG',
          'A.ARW: A.ARW A.JPG',
          'A.jpeg: - A.jpeg',
        ]);
      });

      test('the JPG of the camera goes before one exported next to it',
          () async {
        putAll(['A.ARW', 'A.jpeg', 'A.jpg']);

        expect(await scan(), ['A: A.ARW A.jpg', 'A.jpeg: - A.jpeg']);
      });

      test('the exact name goes before one that differs in case', () async {
        if (ignoresCase(tmp)) return markTestSkipped('This drive ignores case');
        putAll(['a.arw', 'A.JPG', 'a.JPG']);

        expect(await scan(), ['A.JPG: - A.JPG', 'a: a.arw a.JPG']);
      });

      test('of two that differ in the case of .JPG, it is always the same one',
          () async {
        if (ignoresCase(tmp)) return markTestSkipped('This drive ignores case');
        putAll(['A.arw', 'A.jpg', 'A.JPG', 'B.arw', 'B.JPG', 'B.jpg']);

        expect(await scan(), [
          'A: A.arw A.JPG',
          'A.jpg: - A.jpg',
          'B: B.arw B.JPG',
          'B.jpg: - B.jpg',
        ]);
      });

      test('photos in the wrong subfolder are found, too', () async {
        putAll(['RAW/A.ARW', 'RAW/A.JPG', 'JPG/B.ARW']);

        expect(await scan(), ['A: RAW/A.ARW RAW/A.JPG', 'B: JPG/B.ARW -']);
      });
    });

    group('ids', () {
      test('a later import does not take over the decision', () async {
        putAll(['RAW/IMG_1.ARW', 'JPG/IMG_2.JPG', 'IMG_1.ARW', 'IMG_2.JPG']);

        expect(await scan(), [
          'IMG_1: RAW/IMG_1.ARW -',
          'IMG_1.ARW: IMG_1.ARW -',
          'IMG_2: - JPG/IMG_2.JPG',
          'IMG_2.JPG: - IMG_2.JPG',
        ]);
      });

      test('nor does a DNG that was made from another RAW', () async {
        for (final raw in ['NEF', 'ARW', 'raf']) {
          putAll(['$raw.$raw', '$raw.DNG']);
        }
        putAll(['A.JPG', 'A.dng', 'RAW/B.DNG', 'B.ARW']);

        expect(await scan(), [
          'A: A.dng A.JPG',
          'ARW: ARW.ARW -',
          'ARW.DNG: ARW.DNG -',
          // Which is not to say that a photo changes when others join it.
          'B: RAW/B.DNG -',
          'B.ARW: B.ARW -',
          'NEF: NEF.NEF -',
          'NEF.DNG: NEF.DNG -',
          'raf: raf.raf -',
          'raf.DNG: raf.DNG -',
        ]);
      });

      test('the plain name goes to the same photo before and after sorting',
          () async {
        putAll(['A.NEF', 'A.DNG', 'A.JPG', 'A.jpeg', 'B.JPG']);
        String raw(PhotoPair photo) => p.basename(photo.primary.path);
        Future<Map<String, String>> plain() async => {
              for (final photo in await scanPhotos(tmp))
                if (photo.id == photo.stem) photo.id: raw(photo),
            };
        final before = await plain();
        expect(before, {'A': 'A.NEF', 'B': 'B.JPG'});

        final result = await sortPhotos(input: tmp, output: tmp);
        expect(await plain(), before);

        await undoSort(result);
        expect(await plain(), before);
      });

      test('are unique even when a name looks like a path', () async {
        putAll(['RAW/A.ARW', 'A.ARW', 'A.ARW.jpg']);

        final ids = [for (final photo in await scanPhotos(tmp)) photo.id];

        expect(ids.toSet(), hasLength(3));
        expect(ids, containsAll(['A', 'A.ARW']));
      });

      test('photos are ordered by name, then by id', () async {
        putAll(['B.ARW', 'A.ARW', 'RAW/A.ARW', 'RAW/A.DNG', 'C.JPG']);

        expect(await scan(), [
          'A: RAW/A.ARW -',
          'A.ARW: A.ARW -',
          'RAW/A.DNG: RAW/A.DNG -',
          'B: B.ARW -',
          'C: - C.JPG',
        ]);
      });
    });

    group('sidecars', () {
      test('are found next to the photo', () async {
        putAll(['A.ARW', 'A.JPG', 'A.xmp', 'A.ARW.xmp', 'A.JPG.xmp', 'B.xmp']);

        expect(await scan(), ['A: A.ARW A.JPG +A.ARW.xmp +A.JPG.xmp +A.xmp']);
      });

      test('are found in the main folder for a photo that was sorted',
          () async {
        putAll(['RAW/A.ARW', 'JPG/A.JPG', 'a.xmp', 'A.JPG.xmp', 'RAW/A.ARW.xmp']);

        expect(await scan(), [
          'A: RAW/A.ARW JPG/A.JPG +A.JPG.xmp +RAW/A.ARW.xmp +a.xmp',
        ]);
      });

      test('go to the photo beside them before one elsewhere', () async {
        putAll(['A.ARW', 'A.xmp', 'RAW/A.ARW', 'RAW/A.xmp']);

        expect(await scan(), [
          'A: RAW/A.ARW - +RAW/A.xmp',
          'A.ARW: A.ARW - +A.xmp',
        ]);
      });

      test('belong to the file they name', () async {
        putAll(['A.CR2', 'A.DNG', 'A.DNG.xmp', 'A.xmp', 'B.ARW', 'B.JPG.xmp']);

        expect(await scan(), [
          'A: A.CR2 - +A.xmp',
          'A.DNG: A.DNG - +A.DNG.xmp +A.xmp',
          'B: B.ARW -',
        ]);
      });
    });

    group('what is no photo', () {
      test('macOS metadata files', () async {
        putAll(['A.ARW', '._A.ARW', '._A.xmp', 'RAW/._B.ARW', 'JPG/._B.JPG']);

        expect(await scan(), ['A: A.ARW -']);
      });

      test('folders and broken links; working links are photos', () async {
        putAll(['A.ARW/notes.txt', 'elsewhere/B.ARW']);
        final link = linkOrSkip(p.join(tmp.path, 'B.ARW'), 'elsewhere/B.ARW');
        if (link == null) return;
        Link(p.join(tmp.path, 'C.ARW')).createSync('gone');

        expect(await scan(), ['B: B.ARW -']);
      });
    });

    test('a file named RAW is not a folder of photos', () async {
      putAll(['A.ARW', 'RAW']);

      expect(await scan(), ['A: A.ARW -']);
    });

    test('a folder that cannot be read is an error', () async {
      await expectLater(
        scanPhotos(Directory(p.join(tmp.path, 'missing'))),
        throwsA(isA<FileSystemException>()),
      );
    });
  });
}
