import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/raw_preview/byte_source.dart';
import 'package:photo_sorter/core/raw_preview/jpeg_scan.dart';
import 'package:photo_sorter/core/raw_preview/raw_preview_extractor.dart';

import 'raw_files.dart';

/// What each format has to offer: the largest preview, and the smallest one
/// that fills a filmstrip cell.
const expected = {
  'arw': ('6000x4000', '1616x1080'),
  'cr2': ('6000x4000', '6000x4000'),
  'cr3': ('6000x4000', '1620x1080'),
  'dng': ('6000x4000', '1616x1080'),
  'nef': ('6000x4000', '570x380'),
  'orf': ('3200x2400', '3200x2400'),
  'pef': ('6000x4000', '640x480'),
  'raf': ('6000x4000', '6000x4000'),
  'rw2': ('1920x1280', '1920x1280'),
  'srw': ('6000x4000', '6000x4000'),
};

/// The JPEGs in these come from the camera's own JPEG engine and say how they
/// are turned, even when that is not at all.
const saysHowItIsTurned = {'raf', 'rw2'};

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('raw_preview_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  File write(Uint8List bytes, [String name = 'photo.raw']) =>
      File('${dir.path}/$name')..writeAsBytesSync(bytes);

  Future<String> preview(Uint8List bytes) async =>
      describe(await extractPreview(write(bytes)));
  Future<String> thumbnail(Uint8List bytes) async =>
      describe(await extractThumbnail(write(bytes)));

  for (final MapEntry(key: format, value: (make, _)) in rawFiles.entries) {
    final (largest, small) = expected[format]!;

    group(format.toUpperCase(), () {
      test('shows the largest preview', () async {
        final upright = saysHowItIsTurned.contains(format) ? ' turned 1' : '';
        final file = write(make(), 'photo.$format');
        expect(describe(await extractPreview(file)), '$largest$upright');
        expect(describe(await extractThumbnail(file)), '$small$upright');
      });

      test('turns a portrait photo upright', () async {
        final file = write(make(orientation: 8), 'photo.$format');
        expect(describe(await extractPreview(file)), '$largest turned 8');
        expect(describe(await extractThumbnail(file)), '$small turned 8');
      });

      test('reads the preview and little else', () {
        final bytes = make(sensor: 4000000);
        for (final (find, size) in [
          (findPreview, largest),
          (_findSmall, small),
        ]) {
          final file = CountingFile(bytes);
          final found = find(FileSource(file));
          expect(describe(found), startsWith(size));
          expect(file.bytesRead, lessThan(found!.length + 100000));
        }
      });
    });
  }

  group('older and newer cameras of the same make', () {
    test('Nikon keeps the small preview in the maker note', () async {
      expect(await preview(olderNef()), '6000x4000');
      expect(await thumbnail(olderNef()), '570x380');
    });

    test('Olympus counts from the start of the file', () async {
      expect(await preview(olderOrf(orientation: 6)), '3200x2400 turned 6');
    });

    test('OM System starts the maker note with its new name', () async {
      final file = orf(start: 'OM SYSTEM\x00\x00\x00II\x04\x00');
      expect(await preview(file), '3200x2400');
    });

    test('Pentax starts the maker note with its full name', () async {
      expect(await thumbnail(pef(start: 'PENTAX \x00MM')), '640x480');
    });

    test('Leica keeps the large preview in the maker note', () async {
      expect(await preview(olderLeicaDng()), '1472x976');
      expect(await thumbnail(olderLeicaDng()), '1472x976');
      expect(await preview(olderLeicaDng(orientation: 8)), '1472x976 turned 8');
    });

    test('Panasonic adds a preview in full size', () async {
      expect(await preview(rw2(large: true)), '6000x4000');
      expect(await thumbnail(rw2(large: true)), '1920x1280 turned 1');
    });

    test('a CR3 may use 32-bit offsets and sizes', () async {
      expect(await preview(cr3(wide: false)), '6000x4000');
    });
  });

  group('rotation', () {
    Uint8List withPreview(Uint8List jpeg, int orientation) => tiff(
          Ifd({
            0x0112: short(orientation),
            0x0201: Blob(jpeg),
            0x0202: long(jpeg.length),
          }),
        );

    test('covers upside down photos', () async {
      expect(await preview(arw(orientation: 3)), '6000x4000 turned 3');
    });

    test('leaves a preview alone that says how it is turned', () async {
      for (final endian in [Endian.little, Endian.big]) {
        final own = jpeg(
          full,
          exif: exifBlock(orientation: 1, endian: endian),
        );
        expect(await extractPreview(write(withPreview(own, 6))), own);
      }
    });

    test('adds what is missing from details without a rotation', () async {
      final own = jpeg(full, exif: exifBlock());
      expect(await preview(withPreview(own, 6)), '6000x4000 turned 6');
    });

    test('is understood in a RAW file whatever its type', () async {
      final own = jpeg(full);
      for (final six in [long(6), Value(1, 1, (_, _) => [6])]) {
        final file = tiff(Ifd({
          0x0112: six,
          0x0201: Blob(own),
          0x0202: long(own.length),
        }));
        expect(await preview(file), '6000x4000 turned 6');
      }
    });

    test('is added to a preview that says it in a way no decoder understands',
        () async {
      final own = jpeg(full, exif: tiff(Ifd({0x0112: long(6)})));
      final found = await extractPreview(write(withPreview(own, 6)));
      expect(found, withOrientation(own, 6));
    });

    test('leaves a preview alone that is stored upright', () async {
      final upright = jpeg((4000, 6000));
      for (final orientation in [5, 6, 7, 8]) {
        expect(
          await extractPreview(write(withPreview(upright, orientation))),
          upright,
        );
      }
      // Upside down is not something the shape can tell.
      expect(await preview(withPreview(upright, 3)), '4000x6000 turned 3');
    });

    test('ignores values that mean nothing', () async {
      final plain = jpeg(full);
      for (final orientation in [0, 1, 9, 65535]) {
        expect(
          await extractPreview(write(withPreview(plain, orientation))),
          plain,
        );
      }
    });
  });

  test('gets the end that the length in the file leaves out', () async {
    final whole = jpeg(full);
    final file = tiff(Ifd({
      0x0112: short(6),
      0x0201: Blob(whole),
      0x0202: long(whole.length - 2),
    }));
    final found = withOrientation(whole, 6);
    expect(await extractPreview(write(file)), found);
    expect(await extractThumbnail(write(file)), found);
  });

  group('thumbnail', () {
    test('may be as small as asked for', () async {
      final file = write(dng());
      expect(describe(await extractThumbnail(file, minSize: 256)), '256x171');
      expect(describe(await extractThumbnail(file, minSize: 257)), '1616x1080');
      expect(describe(await extractThumbnail(file, minSize: 9000)), '6000x4000');
    });

    test('has black bars only when there is nothing else', () async {
      final small = jpeg(thumb);
      final bars = {0x0201: Blob(small), 0x0202: long(small.length)};
      expect(await thumbnail(tiff(Ifd(bars))), '160x120');

      final both = tiff(Ifd(bars, next: _withPreview((640, 480))));
      final found = await extractThumbnail(write(both), minSize: 100);
      expect(describe(found), '640x480');
    });

    test('is never a mask', () async {
      final mask = jpeg((512, 384));
      final photo = jpeg(full);
      Map<int, Object> image(Uint8List jpeg, int colors) => {
            0x0103: short(7),
            0x0106: short(colors),
            0x0111: Blob(jpeg),
            0x0117: long(jpeg.length),
          };
      final file = tiff(Ifd({
        0xC612: data([1, 6, 0, 0]),
        0x014A: [Ifd(image(mask, 52527)), Ifd(image(photo, 6))],
      }));
      expect(await thumbnail(file), '6000x4000');
    });
  });

  group('a JPG', () {
    Future<String> smaller(Uint8List jpg, {int minSize = 320}) async =>
        describe(await extractJpgThumbnail(write(jpg), minSize: minSize));

    final versions = [
      (smallerVersion, jpeg(medium)),
      (smallerVersion, jpeg((570, 380))),
    ];

    test('has smaller versions of itself', () async {
      for (final endian in [Endian.little, Endian.big]) {
        final jpg = cameraJpg(jpeg(full), versions, endian: endian);
        expect(await smaller(jpg), '570x380');
        expect(await smaller(jpg, minSize: 571), '1616x1080');
        expect(await smaller(jpg, minSize: 1617), 'nothing');
      }
      expect(await smaller(jpeg(full)), 'nothing');
      expect(await smaller(filler(5000)), 'nothing');
    });

    test('turns its smaller version the same way', () async {
      final photo = jpeg(full, exif: exifBlock(orientation: 6));
      expect(await smaller(cameraJpg(photo, versions)), '570x380 turned 6');

      final own = jpeg((570, 380), exif: exifBlock(orientation: 6));
      final jpg = cameraJpg(photo, [(smallerVersion, own)]);
      expect(await extractJpgThumbnail(write(jpg)), own);

      final upright = jpeg((570, 380), exif: exifBlock(orientation: 1));
      final plain = cameraJpg(jpeg(full), [(smallerVersion, upright)]);
      expect(await extractJpgThumbnail(write(plain)), upright);
    });

    test('can come with pictures of something else', () async {
      final small = jpeg((570, 380));
      final jpg = cameraJpg(jpeg(full), [
        (partOfPanorama, small),
        (brightnessMap, small),
        (0, small),
      ]);
      expect(await smaller(jpg), 'nothing');
    });

    test('can have been cropped or turned since', () async {
      expect(
        await smaller(cameraJpg(jpeg((4000, 4000)), versions)),
        'nothing',
      );
      final upright = jpeg((4000, 6000), exif: exifBlock(orientation: 6));
      final standing = [(smallerVersion, jpeg((380, 570)))];
      expect(await smaller(cameraJpg(upright, standing)), 'nothing');

      final photo = jpeg(full, exif: exifBlock(orientation: 6));
      final before = jpeg(medium, exif: exifBlock(orientation: 1));
      expect(
        await smaller(cameraJpg(photo, [(smallerVersion, before)])),
        'nothing',
      );
    });

    test('can have lost its smaller version', () async {
      final jpg = cameraJpg(jpeg(full), versions);
      final photoOnly = jpg.length - versions[0].$2.length - versions[1].$2.length;
      expect(
        await smaller(Uint8List.sublistView(jpg, 0, photoOnly)),
        'nothing',
      );
    });

    test('is read no further than needed', () {
      final jpg = cameraJpg(jpeg(full, data: 4000000), versions);
      final file = CountingFile(jpg);
      final small = findJpgThumbnail(FileSource(file), minSize: 320);
      expect(describe(small), '570x380');
      expect(file.bytesRead, lessThan(small!.length + 100000));
    });
  });

  group('sensor data', () {
    test('is not a preview, even as the only JPEG', () async {
      final only = losslessJpeg(100000);
      expect(await preview(only), 'nothing');
      expect(
        await preview(tiff(Ifd({
          0x0103: short(6),
          0x0111: Blob(only),
          0x0117: long(only.length),
        }))),
        'nothing',
      );
    });

    test('is told from a preview by its kind and by its number of bits',
        () async {
      expect(await preview(jpeg(full, kind: 0xC3)), 'nothing');
      expect(await preview(jpeg(full, bits: 12)), 'nothing');
      for (final kind in [0xC0, 0xC1, 0xC2]) {
        expect(await preview(jpeg(full, kind: kind)), '6000x4000');
      }
    });

    test('of a DNG is not searched for previews', () async {
      // Lossy DNGs are made of ordinary JPEG tiles, each a piece of the photo.
      final tiles = joined([jpeg((512, 512)), jpeg((512, 512))]);
      final file = tiff(Ifd({
        0xC612: data([1, 4, 0, 0]),
        0x0103: short(34892),
        0x0144: Blob(tiles),
      }));
      expect(await preview(file), 'nothing');
      expect(await thumbnail(file), 'nothing');
    });
  });

  group('a preview that the file does not name', () {
    test('is found by searching', () async {
      final file = joined([filler(3000), jpeg(medium), filler(3000)]);
      expect(await preview(file), '1616x1080');
      expect(await thumbnail(file), '1616x1080');
    });

    test('is searched for when only a thumbnail is named', () async {
      final small = jpeg(thumb);
      final named = tiff(Ifd({0x0201: Blob(small), 0x0202: long(small.length)}));
      final file = joined([named, filler(3000), jpeg(medium)]);
      expect(await preview(file), '1616x1080');
      // Going through whole files would make a filmstrip crawl.
      expect(await thumbnail(file), '160x120');
    });
  });

  group('damaged files', () {
    /// Everything that reads photos, none of which may throw or hang.
    void readAll(Uint8List bytes) {
      final source = MemorySource(bytes);
      for (final found in [
        findPreview(source),
        _findSmall(source),
        findJpgThumbnail(source, minSize: 320),
      ]) {
        if (found != null) expect(found.take(2), [0xFF, 0xD8]);
      }
    }

    final files = [
      for (final (make, _) in rawFiles.values) make(orientation: 6),
      for (final make in [olderNef, olderOrf, olderLeicaDng])
        make(orientation: 6),
      cameraJpg(jpeg(full, exif: exifBlock(orientation: 6)), [
        (smallerVersion, jpeg(medium)),
      ]),
    ];

    test('that end early', () {
      for (final bytes in files) {
        for (var end = 0; end < bytes.length; end += 23) {
          readAll(Uint8List.sublistView(bytes, 0, end));
        }
      }
    });

    test('with wrong bytes in them', () {
      final random = Random(1);
      for (final original in files) {
        for (var round = 0; round < 400; round++) {
          final bytes = Uint8List.fromList(original);
          for (var i = 0; i < 1 + round % 20; i++) {
            // Mostly near the start, where the directories are.
            final reach = random.nextBool() ? 600 : bytes.length;
            bytes[random.nextInt(min(reach, bytes.length))] =
                random.nextBool() ? 0xFF : random.nextInt(256);
          }
          readAll(bytes);
        }
      }
    });

    test('whose directories point at themselves', () async {
      final small = jpeg(medium);
      final fields = {0x0201: Blob(small), 0x0202: long(small.length)};
      final bytes = tiff(Ifd({...fields, 0x014A: long(8)}));
      // The main directory is its own successor, too.
      bytes.setAll(8 + 2 + 3 * 12, u32(8, Endian.little));
      expect(await preview(bytes), '1616x1080');
    });

    test('that claim huge numbers of things', () async {
      Value raw(int type, int count, int value) =>
          Value(type, count, (endian, _) => u32(value, endian));
      final small = jpeg(medium);
      final file = CountingFile(tiff(Ifd({
        0x002E: raw(7, 0xFFFFFFFF, 0xFFFFFFFF),
        0x0110: raw(2, 0xFFFFFFFF, 8),
        0x0111: raw(4, 0xFFFFFFFF, 0xFFFFFFF0),
        0x014A: raw(4, 0xFFFFFFFF, 8),
        0x0201: Blob(small),
        0x0202: long(small.length),
        0x8769: raw(4, 0xFFFFFFFF, 0),
      })));
      expect(describe(findPreview(FileSource(file))), '1616x1080');
      expect(file.bytesRead, lessThan(100000));

      // More smaller versions than any camera writes, all over the file.
      final others = List.filled(1000, (smallerVersion, filler(20000)));
      final jpg = CountingFile(cameraJpg(jpeg(full), others));
      expect(findJpgThumbnail(FileSource(jpg), minSize: 320), isNull);
      expect(jpg.bytesRead, lessThan(500000));

      // 65,535 fields in the one directory.
      final crowded = tiff(const Ifd({}))..setAll(8, [0xFF, 0xFF]);
      expect(await preview(crowded), 'nothing');
    });

    test('with a preview of no size, or larger than the file', () async {
      for (final length in [0, 1, 10, 0x7FFFFFFF, 0xFFFFFFFF]) {
        final first = jpeg(full);
        final file = tiff(Ifd(
          {0x0201: Blob(first), 0x0202: long(length)},
          next: _withPreview(medium),
        ));
        expect(await preview(file), '1616x1080', reason: 'length $length');
      }
    });

    test('whose boxes have impossible sizes', () async {
      final whole = cr3();
      final moov = String.fromCharCodes(whole).indexOf('moov') - 4;
      for (final size in [0, 1, 2, 7, 0x7FFFFFFF, 0xFFFFFFFF]) {
        final bytes = Uint8List.fromList(whole)..setAll(moov, u32(size));
        expect(describe(findPreview(MemorySource(bytes))), '6000x4000');
      }
      // A 64-bit size that is negative, or that overflows when added up.
      for (final size in ['8000000000000000', '7fffffffffffffff']) {
        final bytes = joined([
          box('ftyp', ['crx '.codeUnits]),
          [...u32(1), ...'moov'.codeUnits, ...hex(size)],
          filler(100),
        ]);
        expect(await preview(bytes), 'nothing');
      }
    });

    test('with nothing but starts of JPEGs in them', () {
      final starts = joined(List.filled(100000, [0xFF, 0xD8, 0xFF, 0xE0, 0, 6]));
      expect(findPreview(MemorySource(starts)), isNull);

      // Each of these gets as far as the picture data and then runs to the end
      // of the file.
      final open = Uint8List.sublistView(jpeg(medium, data: 0), 0, 105);
      final many = joined(List.filled(20000, open));
      expect(findPreview(MemorySource(many)), isNull);
    });
  });

  group('extractPreview', () {
    test('answers null for files without a picture', () async {
      expect(await preview(Uint8List(0)), 'nothing');
      expect(await preview(filler(5000)), 'nothing');
      expect(await thumbnail(filler(5000)), 'nothing');
    });

    test('reports a file that cannot be read', () async {
      final missing = File('${dir.path}/missing.ARW');
      await expectLater(
        extractPreview(missing),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        extractThumbnail(missing),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        extractJpgThumbnail(missing),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('RAF bounds checking (P1-4)', () {
    test('declared offset+length beyond EOF returns null without throwing', () {
      // 200-byte RAF buffer; header declares a preview at offset 1000 with
      // length 5000 — both well past EOF.
      final buf = Uint8List(200)
        ..setAll(0, 'FUJIFILM'.codeUnits)
        ..setAll(84, u32(1000)) // offset
        ..setAll(88, u32(5000)); // length
      expect(findPreview(MemorySource(buf)), isNull);
    });

    test('declared length extends just past EOF returns null', () {
      final buf = Uint8List(300)
        ..setAll(0, 'FUJIFILM'.codeUnits)
        ..setAll(84, u32(100)) // offset within file
        ..setAll(88, u32(1000)); // 100 + 1000 = 1100 > 300
      expect(findPreview(MemorySource(buf)), isNull);
    });

    test('buffer shorter than RAF header returns null', () {
      final buf = Uint8List(50)..setAll(0, 'FUJIFILM'.codeUnits);
      expect(findPreview(MemorySource(buf)), isNull);
    });

    test('valid in-bounds RAF preview is returned', () {
      const jpegOffset = 92;
      final preview = jpeg(medium);
      final buf = Uint8List(jpegOffset + preview.length)
        ..setAll(0, 'FUJIFILM'.codeUnits)
        ..setAll(84, u32(jpegOffset))
        ..setAll(88, u32(preview.length))
        ..setAll(jpegOffset, preview);
      expect(findPreview(MemorySource(buf)), preview);
    });
  });
}

Uint8List? _findSmall(ByteSource source) => findThumbnail(source, minSize: 320);

/// A directory with a JPEG of this [size].
Ifd _withPreview((int, int) size) {
  final preview = jpeg(size);
  return Ifd({0x0201: Blob(preview), 0x0202: long(preview.length)});
}
