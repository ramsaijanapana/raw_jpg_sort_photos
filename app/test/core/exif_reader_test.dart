// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/exif_reader.dart';

import 'raw_files.dart';

void main() {
  group('readExifSummary — real JPEG sample', () {
    test('Canon_EOS_70D.JPG returns non-null summary with shutter+aperture+iso',
        () async {
      const path = '/home/user/test_photos/Canon_EOS_70D.JPG';
      final file = File(path);
      if (!file.existsSync()) {
        markTestSkipped('Test file not found at $path');
        return;
      }

      final bytes = await file.readAsBytes();
      final summary = readExifSummary(bytes);

      print('\n--- EXIF from Canon_EOS_70D.JPG ---');
      if (summary != null) {
        print('  camera:   ${summary.camera}');
        print('  shutter:  ${summary.shutter}');
        print('  aperture: ${summary.aperture}');
        print('  iso:      ${summary.iso}');
        print('  focal:    ${summary.focal}');
        print('  line:     ${summary.line}');
      } else {
        print('  (null)');
      }
      print('-----------------------------------\n');

      expect(summary, isNotNull);
      // At least two of shutter/aperture/iso must be parsed.
      final parsed = [summary!.shutter, summary.aperture, summary.iso]
          .where((s) => s != null)
          .length;
      expect(
        parsed,
        greaterThanOrEqualTo(2),
        reason:
            'Expected at least shutter+aperture or aperture+iso to be parsed '
            'from Canon_EOS_70D.JPG, got line: "${summary.line}"',
      );
    });
  });

  group('readExifSummary — real RAW sample (NEF header)', () {
    test('Nikon_D90.NEF header bytes return non-null or graceful null', () async {
      const path = '/home/user/test_photos/Nikon_D90.NEF';
      final file = File(path);
      if (!file.existsSync()) {
        markTestSkipped('Test file not found at $path');
        return;
      }

      // Read first 512 KB for EXIF parsing.
      final raf = await file.open();
      final length = (await file.length()).clamp(0, 512 * 1024);
      final bytes = await raf.read(length);
      await raf.close();

      print('\n--- EXIF from Nikon_D90.NEF (first 512KB) ---');
      final summary = readExifSummary(bytes);
      if (summary != null) {
        print('  camera:   ${summary.camera}');
        print('  shutter:  ${summary.shutter}');
        print('  aperture: ${summary.aperture}');
        print('  iso:      ${summary.iso}');
        print('  focal:    ${summary.focal}');
        print('  line:     ${summary.line}');
      } else {
        print('  (null — ExifIFD may be beyond first 512KB)');
      }
      print('---------------------------------------------\n');

      // Result is either non-null (preferred) or null — must NOT throw.
      // No assertion other than no-throw; NEF ExifIFD might be out of range.
      // This exercises the code path, not a specific value.
      expect(() => readExifSummary(bytes), returnsNormally);
    });
  });

  group('readExifSummary — malformed / edge cases', () {
    test('empty bytes → null, no throw', () {
      expect(readExifSummary(Uint8List(0)), isNull);
    });

    test('random bytes → null, no throw', () {
      final bytes = Uint8List.fromList(List.generate(256, (i) => i % 256));
      expect(readExifSummary(bytes), isNull);
    });

    test('truncated JPEG header → null, no throw', () {
      // FF D8 FF E1 then truncated
      final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0x00]);
      expect(readExifSummary(bytes), isNull);
    });

    test('JPEG without EXIF APP1 → null, no throw', () {
      // Minimal JPEG with JFIF APP0 but no Exif APP1
      final bytes = Uint8List.fromList([
        0xFF, 0xD8, // SOI
        0xFF, 0xE0, // APP0 (JFIF)
        0x00, 0x10, // length 16
        0x4A, 0x46, 0x49, 0x46, 0x00, // 'JFIF\0'
        0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
        0xFF, 0xD9, // EOI
      ]);
      expect(readExifSummary(bytes), isNull);
    });

    test('TIFF bytes with wrong magic → null, no throw', () {
      // II byte order but magic != 42
      final bytes = Uint8List.fromList([
        0x49, 0x49, // 'II' little-endian
        0x00, 0x00, // magic = 0 (invalid)
        0x08, 0x00, 0x00, 0x00, // IFD offset = 8
        0x00, 0x00, // 0 entries
      ]);
      // Should not throw even with invalid magic.
      expect(() => readExifSummary(bytes), returnsNormally);
    });

    test('null-like minimum TIFF (II, valid magic, 0 entries) → null, no throw',
        () {
      final bytes = Uint8List.fromList([
        0x49, 0x49, // 'II' little-endian
        0x2A, 0x00, // magic = 42
        0x08, 0x00, 0x00, 0x00, // IFD0 offset = 8
        0x00, 0x00, // 0 IFD entries
        0x00, 0x00, 0x00, 0x00, // next IFD = 0
      ]);
      expect(readExifSummary(bytes), isNull);
    });
  });

  group('readExif', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('exif_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<ExifSummary?> read(String name, Uint8List bytes) =>
        readExif(File('${dir.path}/$name')..writeAsBytesSync(bytes));

    void expectAll(ExifSummary? summary, String camera) {
      expect(summary, isNotNull);
      expect(
        summary!.line,
        '$camera · 1/250s · f/2.8 · ISO 400 · 50mm',
      );
      expect(summary.lens, 'Test 50mm F1.8');
      expect(summary.bias, '−0.3 EV');
      expect(summary.capturedAt, DateTime(2026, 9, 12, 9, 5, 7));
    }

    for (final MapEntry(key: format, value: (make, camera))
        in rawFiles.entries) {
      test('knows everything about a ${format.toUpperCase()}', () async {
        expectAll(await read('photo.$format', make()), camera);
      });
    }

    test('knows everything about a JPG', () async {
      final photo = jpeg(full, exif: exifBlock());
      expectAll(await read('photo.jpg', photo), 'Test camera');
    });

    test('finds details at the far end of a RAW file', () async {
      final bytes = tiff(Ifd({
        // More than a megabyte of picture data before the directory.
        0x0100: data(filler(1500000)),
        0x0110: text('Far away'),
        0x8769: [exposure()],
      }));
      expectAll(await read('photo.dng', bytes), 'Far away');
    });

    test('finds details behind other blocks of a JPG', () async {
      final photo = jpeg(full, exif: exifBlock());
      final block = [0xFF, 0xE2, 0xFF, 0xFF, ...filler(65533)];
      final bytes = joined([
        photo.sublist(0, 2),
        for (var i = 0; i < 6; i++) block,
        photo.sublist(2),
      ]);
      expectAll(await read('photo.jpg', bytes), 'Test camera');
    });

    test('fills gaps of a Panasonic from the JPEG inside', () async {
      final preview = jpeg((1920, 1280), exif: exifBlock());
      final bytes = tiff(
        Ifd({
          0x0110: text('DMC-LX3'),
          0x002E: data(preview),
          0x8769: [
            Ifd({0x829A: fraction(1, 60)}),
          ],
        }),
        magic: 0x55,
      );
      final summary = await read('photo.rw2', bytes);
      expect(summary!.line, 'DMC-LX3 · 1/60s · f/2.8 · ISO 400 · 50mm');
      expect(summary.lens, 'Test 50mm F1.8');
    });

    test('answers null for files without details', () async {
      expect(await read('empty.jpg', Uint8List(0)), isNull);
      expect(await read('plain.jpg', jpeg(full)), isNull);
      expect(await read('other.arw', filler(5000)), isNull);
      expect(await readExif(File('${dir.path}/missing.jpg')), isNull);
      expect(await readExif(File(dir.path)), isNull);
    });
  });

  group('values', () {
    /// What is made of a photo whose details are only these [fields].
    ExifSummary? summary(Map<int, Object> fields) =>
        readExifSummary(tiff(Ifd({0x8769: [Ifd(fields)]})));

    test('of the shutter speed', () {
      for (final (numerator, denominator, shown) in [
        (1, 250, '1/250s'),
        (10, 2500, '1/250s'),
        (1, 8000, '1/8000s'),
        (333, 10000, '1/30s'),
        (1, 3, '1/3s'),
        (2, 3, '0.7s'),
        (4, 10, '0.4s'),
        (1, 1, '1s'),
        (30, 1, '30s'),
        (13, 10, '1.3s'),
        (25, 10, '2.5s'),
        (0, 1, null),
        (0, 0, null),
        (1, 0, null),
        (4294967295, 0, null),
      ]) {
        expect(
          summary({0x829A: fraction(numerator, denominator)})?.shutter,
          shown,
          reason: '$numerator/$denominator',
        );
      }
    });

    test('of the aperture', () {
      for (final (numerator, denominator, shown) in [
        (28, 10, 'f/2.8'),
        (8, 1, 'f/8'),
        (18, 10, 'f/1.8'),
        (3999, 1000, 'f/4'),
        (95, 100, 'f/0.95'),
        (9, 10, 'f/0.9'),
        (999, 1000, 'f/1'),
        (0, 1, null),
        (0, 0, null),
      ]) {
        expect(
          summary({0x829D: fraction(numerator, denominator)})?.aperture,
          shown,
          reason: '$numerator/$denominator',
        );
      }
    });

    test('of the focal length', () {
      for (final (numerator, denominator, shown) in [
        (50, 1, '50mm'),
        (6765, 1000, '7mm'),
        (0, 1, null),
        (0, 0, null),
      ]) {
        expect(
          summary({0x920A: fraction(numerator, denominator)})?.focal,
          shown,
          reason: '$numerator/$denominator',
        );
      }
    });

    test('of the exposure compensation', () {
      for (final (numerator, denominator, shown) in [
        (0, 1, null),
        (0, 0, null),
        (1, 0, null),
        (1, 3, '+0.3 EV'),
        (2, 3, '+0.7 EV'),
        (-2, 3, '−0.7 EV'),
        (2, -3, '−0.7 EV'),
        (1, 1, '+1 EV'),
        (-30, 10, '−3 EV'),
        (3, 2, '+1.5 EV'),
        (1, 100, null),
        (-1, 100, null),
      ]) {
        expect(
          summary({0x9204: signedFraction(numerator, denominator)})?.bias,
          shown,
          reason: '$numerator/$denominator',
        );
        // A Leica M8 gives it the type for numbers that are never negative.
        final unsigned = fraction(
          numerator.toUnsigned(32),
          denominator.toUnsigned(32),
        );
        expect(
          summary({0x9204: unsigned})?.bias,
          shown,
          reason: '$numerator/$denominator without a sign',
        );
      }
    });

    test('that no camera can mean are left out', () {
      const most = 0xFFFFFFFF;
      for (final (field, nonsense) in [
        (0x829A, [(1, most), (1, 5000000), (1000000, 1), (most, 1)]),
        (0x829D, [(1, 100), (1, most), (65535, 1), (most, 1)]),
        (0x920A, [(1, 10), (1, most), (65535, 1), (most, 1)]),
        (0x9204, [(100, 1), (-100 & most, 1), (0x7FFFFFFF, 1)]),
      ]) {
        for (final (numerator, denominator) in nonsense) {
          expect(
            summary({field: fraction(numerator, denominator)}),
            isNull,
            reason: '$numerator/$denominator in field $field',
          );
        }
      }
      expect(summary({0x8831: long(most)}), isNull);

      // The main directory may know better.
      final details = readExifSummary(tiff(Ifd({
        0x829A: fraction(1, 60),
        0x8769: [
          Ifd({0x829A: fraction(1000000, 1)}),
        ],
      })));
      expect(details?.shutter, '1/60s');
    });

    test('that are missing leave no gap in the line', () {
      final line = summary({
        0x829A: fraction(1, 60),
        0x829D: fraction(0, 0),
        0x8827: short(200),
        0x920A: fraction(0, 1),
      })?.line;
      expect(line, '1/60s · ISO 200');
    });

    test('of the sensitivity above what the first field can hold', () {
      expect(summary({0x8827: short(51200)})?.iso, 'ISO 51200');
      for (final field in [0x8831, 0x8832, 0x8833]) {
        for (final first in [0, 65535]) {
          expect(
            summary({0x8827: short(first), field: long(102400)})?.iso,
            'ISO 102400',
          );
        }
        expect(summary({field: long(102400)})?.iso, 'ISO 102400');
      }
      expect(summary({0x8827: short(65535)}), isNull);
      expect(summary({0x8827: short(0)}), isNull);
    });

    test('of a lens the camera does not know', () {
      expect(summary({0xA434: text('FE 85mm F1.8')})?.lens, 'FE 85mm F1.8');
      expect(summary({0xA434: text('----')}), isNull);
      expect(summary({0xA434: text('   ')}), isNull);
    });

    test('of the time the photo was taken', () {
      final time = DateTime(2024, 2, 29, 23, 59, 58);
      expect(
        summary({0x9003: text('2024:02:29 23:59:58')})?.capturedAt,
        time,
      );
      expect(
        summary({0x9004: text('2024:02:29 23:59:58')})?.capturedAt,
        time,
      );
      for (final unset in [
        '0000:00:00 00:00:00',
        '    :  :     :  :  ',
        '2024:13:01 10:00:00',
        '2023:02:29 10:00:00',
        '2024:02',
        'yesterday',
      ]) {
        expect(summary({0x9003: text(unset)}), isNull, reason: unset);
      }
    });
  });

  test('damaged files never throw', () {
    final random = Random(2);
    final photos = [
      for (final (make, _) in rawFiles.values) make(),
      jpeg(full, exif: exifBlock()),
    ];
    for (final photo in photos) {
      for (var end = 0; end < photo.length; end += 29) {
        readExifSummary(Uint8List.sublistView(photo, 0, end));
      }
      for (var round = 0; round < 400; round++) {
        final bytes = Uint8List.fromList(photo);
        for (var i = 0; i < 1 + round % 20; i++) {
          bytes[random.nextInt(min(1500, bytes.length))] =
              random.nextBool() ? 0xFF : random.nextInt(256);
        }
        readExifSummary(bytes);
      }
    }
  });
}
