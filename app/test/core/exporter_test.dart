import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/exporter.dart';
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/scanner.dart';

import 'file_helpers.dart';

void main() {
  late Directory src;
  late Directory dest;

  setUp(() async {
    src = await Directory.systemTemp.createTemp('exporter_src_');
    dest = await Directory.systemTemp.createTemp('exporter_dest_');
  });

  tearDown(() async {
    await src.delete(recursive: true);
    await dest.delete(recursive: true);
  });

  Future<File> createFile(String path, [String content = 'data']) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
    return f;
  }

  Future<PhotoPair> makePair({
    required String stem,
    required String rawExt,
    String? jpgExt,
  }) async {
    final rawFile = await createFile(p.join(src.path, '$stem$rawExt'), 'raw_content');
    File? jpgFile;
    if (jpgExt != null) {
      jpgFile = await createFile(p.join(src.path, '$stem$jpgExt'), 'jpg_content');
    }
    return PhotoPair(stem: stem, raw: rawFile, jpg: jpgFile);
  }

  group('exportKept', () {
    test('copies kept RAW files', () async {
      final pair = await makePair(stem: 'DSC_0001', rawExt: '.arw');
      final session = CullSession({'DSC_0001': CullFlag.keep});

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: false,
      );

      expect(result.copied, 1);
      expect(File(p.join(dest.path, 'DSC_0001.arw')).existsSync(), isTrue);
    });

    test('copies kept RAW and JPG when includeJpgs=true', () async {
      final pair = await makePair(stem: 'DSC_0002', rawExt: '.nef', jpgExt: '.jpg');
      final session = CullSession({'DSC_0002': CullFlag.keep});

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: true,
      );

      expect(result.copied, 2);
      expect(File(p.join(dest.path, 'DSC_0002.nef')).existsSync(), isTrue);
      expect(File(p.join(dest.path, 'DSC_0002.jpg')).existsSync(), isTrue);
    });

    test('respects includeJpgs=false: only copies RAW', () async {
      final pair = await makePair(stem: 'DSC_0003', rawExt: '.cr2', jpgExt: '.jpg');
      final session = CullSession({'DSC_0003': CullFlag.keep});

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: false,
      );

      expect(result.copied, 1);
      expect(File(p.join(dest.path, 'DSC_0003.cr2')).existsSync(), isTrue);
      expect(File(p.join(dest.path, 'DSC_0003.jpg')).existsSync(), isFalse);
    });

    test('skips non-keep flagged pairs', () async {
      final pair1 = await makePair(stem: 'DSC_0004', rawExt: '.arw');
      final pair2 = await makePair(stem: 'DSC_0005', rawExt: '.arw');
      final pair3 = await makePair(stem: 'DSC_0006', rawExt: '.arw');

      final session = CullSession({
        'DSC_0004': CullFlag.keep,
        'DSC_0005': CullFlag.skip,
        // DSC_0006 is undecided
      });

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair1, pair2, pair3],
        session: session,
        includeJpgs: false,
      );

      expect(result.copied, 1);
      expect(File(p.join(dest.path, 'DSC_0004.arw')).existsSync(), isTrue);
      expect(File(p.join(dest.path, 'DSC_0005.arw')).existsSync(), isFalse);
      expect(File(p.join(dest.path, 'DSC_0006.arw')).existsSync(), isFalse);
    });

    test('skips skip-flagged pairs', () async {
      final pair = await makePair(stem: 'DSC_0007', rawExt: '.nef', jpgExt: '.jpg');
      final session = CullSession({'DSC_0007': CullFlag.skip});

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: true,
      );

      expect(result.copied, 0);
    });

    test('skips undecided pairs', () async {
      final pair = await makePair(stem: 'DSC_0008', rawExt: '.arw');
      final session = CullSession(); // all undecided by default

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: false,
      );

      expect(result.copied, 0);
    });

    test('creates destination directory if needed', () async {
      final newDest = Directory(p.join(dest.path, 'subdir', 'nested'));
      final pair = await makePair(stem: 'DSC_0009', rawExt: '.arw');
      final session = CullSession({'DSC_0009': CullFlag.keep});

      final result = await exportKept(
        source: src,
        destination: newDest,
        pairs: [pair],
        session: session,
        includeJpgs: false,
      );

      expect(result.copied, 1);
      expect(newDest.existsSync(), isTrue);
    });

    test('returned outputPath matches destination', () async {
      final pair = await makePair(stem: 'DSC_0010', rawExt: '.arw');
      final session = CullSession({'DSC_0010': CullFlag.keep});

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: false,
      );

      expect(result.outputPath, dest.path);
    });

    test('never overwrites a different photo of the same name', () async {
      final pair = await makePair(stem: 'DSC_0011', rawExt: '.arw');
      // Pre-create file at destination with different content
      await createFile(p.join(dest.path, 'DSC_0011.arw'), 'old_content');

      final session = CullSession({'DSC_0011': CullFlag.keep});
      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: false,
      );

      expect(result.copied, 1);
      expect(result.renamed, 1);
      expect(treeOf(dest), {
        'DSC_0011.arw': 'old_content',
        'DSC_0011 (1).arw': 'raw_content',
      });
    });

    test('handles raw-only pair with includeJpgs=true gracefully', () async {
      final pair = await makePair(stem: 'DSC_0012', rawExt: '.arw'); // no jpg
      final session = CullSession({'DSC_0012': CullFlag.keep});

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair],
        session: session,
        includeJpgs: true,
      );

      // Only RAW copied since jpg is null
      expect(result.copied, 1);
    });

    test('skips a missing source raw, still copies the rest (P0-7)', () async {
      // pair1: source RAW exists. pair2: source RAW deleted before export.
      final pair1 = await makePair(stem: 'GOOD', rawExt: '.arw');
      final pair2 = await makePair(stem: 'GONE', rawExt: '.arw');
      // Remove the source for pair2 so its copy must be skipped, not abort all.
      await pair2.raw!.delete();

      final session = CullSession({
        'GOOD': CullFlag.keep,
        'GONE': CullFlag.keep,
      });

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [pair2, pair1], // missing one first to prove it doesn't abort
        session: session,
        includeJpgs: false,
      );

      // Only the existing source was copied; count reflects successes only.
      expect(result.copied, 1);
      expect(File(p.join(dest.path, 'GOOD.arw')).existsSync(), isTrue);
      expect(File(p.join(dest.path, 'GONE.arw')).existsSync(), isFalse);
    });

    test('empty pairs list returns zero copied', () async {
      final session = CullSession();

      final result = await exportKept(
        source: src,
        destination: dest,
        pairs: [],
        session: session,
        includeJpgs: true,
      );

      expect(result.copied, 0);
    });
  });

  group('exportKept — a whole shoot', () {
    /// Exports every photo in [folder] whose id is in [kept], or all of them.
    Future<ExportResult> export(
      Directory folder,
      Directory destination, {
      Set<String>? kept,
      bool includeJpgs = true,
      bool includeSidecars = true,
      void Function(SortProgress)? onProgress,
      bool Function()? shouldCancel,
    }) async {
      final photos = await scanPhotos(folder);
      return exportKept(
        source: folder,
        destination: destination,
        pairs: photos,
        session: CullSession({
          for (final photo in photos)
            if (kept == null || kept.contains(photo.id)) photo.id: CullFlag.keep,
        }),
        includeJpgs: includeJpgs,
        includeSidecars: includeSidecars,
        onProgress: onProgress,
        shouldCancel: shouldCancel,
      );
    }

    group('into the folder being reviewed', () {
      test('leaves the originals alone', () async {
        put(src, 'IMG_1.ARW', 'raw');
        put(src, 'IMG_1.JPG', 'jpg');
        final before = treeOf(src);

        final result = await export(src, src);

        expect(result.copied, 0);
        expect(result.alreadyThere, 2);
        expect(treeOf(src), before);
      });

      test('also when a link leads there', () async {
        put(src, 'IMG_1.ARW', 'raw');
        final link = linkOrSkip(p.join(dest.path, 'link'), src.path);
        if (link == null) return;

        final result = await export(src, Directory(link.path));

        expect(result.alreadyThere, 1);
        expect(treeOf(src), {'IMG_1.ARW': 'raw'});
      });

      test('also when it is the RAW folder of the shoot', () async {
        put(src, 'RAW/IMG_1.ARW', 'raw');
        put(src, 'JPG/IMG_1.JPG', 'jpg');

        final result = await export(src, Directory(p.join(src.path, 'RAW')));

        expect(result.alreadyThere, 1);
        expect(result.copied, 1);
        expect(treeOf(src), {
          'RAW/IMG_1.ARW': 'raw',
          'JPG/IMG_1.JPG': 'jpg',
          'RAW/IMG_1.JPG': 'jpg',
        });
      });
    });

    group('names in use', () {
      test('RAW, JPG and edits get the same number', () async {
        put(src, 'IMG_1.ARW', 'raw');
        put(src, 'IMG_1.JPG', 'jpg');
        put(src, 'IMG_1.xmp', 'edits');
        put(dest, 'IMG_1.JPG', 'last week');

        final result = await export(src, dest);

        expect(result.copied, 3);
        expect(result.renamed, 1, reason: 'one photo, though three files');
        expect(treeOf(dest), {
          'IMG_1.JPG': 'last week',
          'IMG_1 (1).ARW': 'raw',
          'IMG_1 (1).JPG': 'jpg',
          'IMG_1 (1).xmp': 'edits',
        });
      });

      test('exporting again adds nothing', () async {
        put(src, 'IMG_1.ARW', 'raw');
        put(src, 'IMG_1.JPG', 'jpg');
        put(src, 'IMG_2.ARW', 'raw 2');
        put(dest, 'IMG_1.ARW', 'last week');
        await export(src, dest);
        final after = treeOf(dest);

        final again = await export(src, dest);

        expect(again.copied, 0);
        expect(again.alreadyThere, 3);
        expect(again.renamed, 0);
        expect(treeOf(dest), after);

        // Leaving the JPGs out does not make it a different photo.
        await export(src, dest, includeJpgs: false);
        expect(treeOf(dest), after);
      });

      test('two kept photos of the same name both arrive', () async {
        put(src, 'RAW/IMG_1.ARW', 'first card');
        put(src, 'IMG_1.ARW', 'second card');

        final result = await export(src, dest);

        expect(result.copied, 2);
        expect(
          treeOf(dest).values,
          unorderedEquals(['first card', 'second card']),
        );
      });

      test('a JPG shared by two RAW files is exported once', () async {
        put(src, 'IMG_1.CR2', 'raw');
        put(src, 'IMG_1.DNG', 'converted');
        put(src, 'IMG_1.JPG', 'jpg');

        final result = await export(src, dest);

        expect(result.copied, 3);
        expect(result.alreadyThere, 0);
        expect(treeOf(dest), treeOf(src));
      });

      test('two photos of the same name that share a JPG both arrive',
          () async {
        put(src, 'RAW/IMG_1.ARW', 'first');
        put(src, 'JPG/IMG_1.ARW', 'second, in the wrong folder');
        put(src, 'JPG/IMG_1.JPG', 'jpg');

        final result = await export(src, dest);

        expect(result.failures, isEmpty);
        expect(result.copied, 3);
        expect(
          treeOf(dest).values,
          unorderedEquals(['first', 'second, in the wrong folder', 'jpg']),
        );
        expect((await export(src, dest)).copied, 0);
      });

      test('edits made at the destination are not replaced', () async {
        put(src, 'IMG_1.ARW', 'raw');
        put(src, 'IMG_1.xmp', 'edits');
        await export(src, dest);
        put(dest, 'IMG_1.xmp', 'edited in Lightroom since');
        final after = treeOf(dest);

        final again = await export(src, dest);

        expect(again.alreadyThere, 1);
        expect(again.failures.single.reason, contains('edits'));
        expect(treeOf(dest), after);
      });
    });

    group('what is included', () {
      setUp(() {
        put(src, 'IMG_1.ARW');
        put(src, 'IMG_1.JPG');
        put(src, 'IMG_1.xmp');
        put(src, 'IMG_1.JPG.xmp');
        put(src, 'IMG_2.JPG');
        put(src, 'IMG_2.JPG.xmp');
        put(src, 'IMG_3.ARW');
      });

      test('everything', () async {
        final result = await export(src, dest);

        expect(result.copied, 7);
        expect(treeOf(dest), treeOf(src));
      });

      test('a photo that exists only as JPG, always', () async {
        await export(src, dest, includeJpgs: false, includeSidecars: false);

        expect(
          treeOf(dest).keys,
          unorderedEquals(['IMG_1.ARW', 'IMG_2.JPG', 'IMG_3.ARW']),
        );
      });

      test('edits only with the file they are for', () async {
        await export(src, dest, includeJpgs: false);

        expect(
          treeOf(dest).keys,
          unorderedEquals([
            'IMG_1.ARW',
            'IMG_1.xmp',
            'IMG_2.JPG',
            'IMG_2.JPG.xmp',
            'IMG_3.ARW',
          ]),
        );
      });

      test('a photo shown through a link, as a real file', () async {
        put(src, 'elsewhere/IMG_4.ARW', 'linked');
        final link =
            linkOrSkip(p.join(src.path, 'IMG_4.ARW'), 'elsewhere/IMG_4.ARW');
        if (link == null) return;

        await export(src, dest, kept: {'IMG_4'});

        expect(treeOf(dest), {'IMG_4.ARW': 'linked'});
      });
    });

    test('copies keep the modified time', () async {
      final taken = DateTime(2019, 5, 4, 12);
      put(src, 'IMG_1.ARW').setLastModifiedSync(taken);

      await export(src, dest);

      final copy = File(p.join(dest.path, 'IMG_1.ARW'));
      expect(copy.lastModifiedSync(), taken);
    });

    test('reports progress before each file', () async {
      put(src, 'IMG_1.ARW');
      put(src, 'IMG_1.JPG');
      put(src, 'IMG_1.xmp');
      put(src, 'IMG_2.ARW');
      put(src, 'IMG_3.ARW');

      final seen = <String>[];
      await export(
        src,
        dest,
        kept: {'IMG_1', 'IMG_3'},
        onProgress: (s) {
          seen.add('${s.current}/${s.total} ${s.fileName}');
          expect(File(p.join(dest.path, s.fileName)).existsSync(), isFalse);
        },
      );

      expect(seen, [
        '1/4 IMG_1.ARW',
        '2/4 IMG_1.JPG',
        '3/4 IMG_1.xmp',
        '4/4 IMG_3.ARW',
      ]);
    });

    test('stops between photos when cancelled', () async {
      for (var i = 1; i <= 4; i++) {
        put(src, 'IMG_$i.ARW');
        put(src, 'IMG_$i.JPG');
      }
      var stop = false;

      final result = await export(
        src,
        dest,
        onProgress: (s) => stop |= s.fileName == 'IMG_2.ARW',
        shouldCancel: () => stop,
      );

      expect(result.cancelled, isTrue);
      expect(result.copied, 4);
      expect(
        treeOf(dest).keys,
        unorderedEquals(['IMG_1.ARW', 'IMG_1.JPG', 'IMG_2.ARW', 'IMG_2.JPG']),
      );
    });

    group('trouble', () {
      test('one bad file is reported, the rest is exported', () async {
        for (var i = 1; i <= 3; i++) {
          put(src, 'IMG_$i.ARW');
          put(src, 'IMG_$i.JPG');
        }
        final photos = await scanPhotos(src);
        File(p.join(src.path, 'IMG_1.ARW')).deleteSync();
        File(p.join(src.path, 'IMG_2.ARW')).deleteSync();
        Directory(p.join(src.path, 'IMG_2.ARW')).createSync();

        final result = await exportKept(
          source: src,
          destination: dest,
          pairs: photos,
          session: CullSession({for (final x in photos) x.id: CullFlag.keep}),
          includeJpgs: true,
        );

        expect(
          {for (final f in result.failures) p.basename(f.path): f.reason},
          {
            'IMG_1.ARW': 'The file is no longer there',
            'IMG_2.ARW': 'The file can’t be read',
          },
        );
        expect(result.copied, 4);
        expect(result.stoppedReason, isNull);
      });

      test('a full disk stops it and leaves only whole photos', () async {
        final small = smallDisk(300);
        if (small == null) return markTestSkipped('Needs a disk of its own');
        for (var i = 1; i <= 6; i++) {
          put(src, 'IMG_$i.ARW', '$i${'x' * 100 * 1024}');
        }
        final originals = treeOf(src);

        final result = await export(src, small);

        expect(result.stoppedReason, contains('full'));
        expect(result.copied, inInclusiveRange(1, 3));
        final copies = treeOf(small);
        expect(copies, hasLength(result.copied));
        copies.forEach((name, content) => expect(content, originals[name]));
        expect(treeOf(src), originals);
      });

      test('an unplugged drive stops it', () async {
        for (var i = 1; i <= 20; i++) {
          put(src, 'IMG_$i.ARW');
        }

        final result = await export(
          src,
          dest,
          onProgress: (s) {
            if (s.current == 3) dest.renameSync('${dest.path}-away');
          },
        );
        Directory('${dest.path}-away').renameSync(dest.path);

        expect(result.stoppedReason, contains('destination'));
        // The second copy may not have been safe on the disk yet.
        expect(result.copied, inInclusiveRange(1, 2));
        final photos = treeOf(dest).keys.where((name) => name.endsWith('.ARW'));
        expect(photos, hasLength(result.copied));
      });

      test('a destination that cannot be created is an error', () async {
        put(src, 'IMG_1.ARW');
        final blocker = put(dest, 'file');

        await expectLater(
          export(src, Directory(p.join(blocker.path, 'out'))),
          throwsA(isA<FileSystemException>()),
        );
      });
    });
  });
}
