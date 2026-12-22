import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/raw_preview/byte_source.dart';
import 'package:photo_sorter/core/raw_preview/jpeg_scan.dart';

import 'raw_files.dart';

/// Bytes that keep count of how often somebody looks at them.
class CountingSource extends MemorySource {
  CountingSource(super.bytes);
  int looks = 0;

  @override
  Uint8List? read(int offset, int count) {
    looks++;
    return super.read(offset, count);
  }
}

void main() {
  group('findJpegs', () {
    /// The JPEGs found in [parts] put together.
    List<Uint8List> find(List<List<int>> parts) {
      final bytes = joined(parts);
      return [
        for (final (:offset, :length) in findJpegs(MemorySource(bytes)))
          Uint8List.sublistView(bytes, offset, offset + length),
      ];
    }

    test('returns nothing for empty buffer', () {
      expect(find([]), isEmpty);
    });

    test('returns nothing for buffer too small', () {
      expect(find([Uint8List(3)]), isEmpty);
    });

    test('returns nothing when no JPEG markers present', () {
      expect(find([[0, 1, 2, 3, 4, 5]]), isEmpty);
    });

    test('returns nothing for SOI without EOI', () {
      expect(find([[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x01]]), isEmpty);
      final whole = jpeg(medium);
      expect(find([Uint8List.sublistView(whole, 0, whole.length - 2)]), isEmpty);
    });

    test('finds a single JPEG exactly', () {
      final one = jpeg(medium);
      expect(find([one]), [one]);
    });

    test('finds JPEG embedded at offset with garbage around it', () {
      final one = jpeg(medium);
      expect(find([[0, 1, 2, 3, 4], one, [0xAB, 0xCD]]), [one]);
    });

    test('finds all of them, whatever their size or kind', () {
      final (first, second, third) =
          (jpeg(thumb), losslessJpeg(50000), jpeg(full));
      expect(find([first, filler(10), second, third]), [first, second, third]);
    });

    test('leaves out the thumbnail inside another one', () {
      final outer = jpeg(full, exif: joined([exifBlock(), jpeg(thumb)]));
      expect(find([filler(10), outer, filler(10)]), [outer]);
    });

    test('goes on after a start that leads nowhere', () {
      final one = jpeg(medium);
      for (final start in [
        [0xFF, 0xD8],
        [0xFF, 0xD8, 0xFF, 0xD8],
        [0xFF, 0xD8, 0xFF, 0x00],
        [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x01],
        [0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF],
        [0xFF, 0xFF, 0xFF],
      ]) {
        expect(find([start, one]), [one], reason: '$start');
      }
    });

    test('follows restart markers, padding and several scans', () {
      final scan = [0xFF, 0xDA, 0x00, 0x03, 0x01];
      final progressive = joined([
        [0xFF, 0xD8],
        [0xFF, 0xFF, 0xFF, 0xC2, 0x00, 0x05, 8, 0, 9],
        [...scan, 1, 2, 0xFF, 0xD0, 3, 0xFF, 0xD7, 4, 0xFF, 0x00, 5],
        [0xFF, 0xC4, 0x00, 0x04, 0xFF, 0xD9],
        [...scan, 1, 2, 3, 0xFF, 0xFF, 0xD1, 4, 0xFF, 0xFF],
        [0xFF, 0xD9],
      ]);
      expect(find([progressive, filler(10)]), [progressive]);
    });

    test('finds a JPEG that lies across the pieces it reads', () {
      final one = jpeg(medium);
      for (var gap = 0; gap < 22000; gap++) {
        final bytes = filler(gap + one.length + 9)..setAll(gap, one);
        expect(
          findJpegs(FileSource(CountingFile(bytes))),
          [(offset: gap, length: one.length)],
        );
      }
      // The same for the end marker behind the picture data.
      for (var data = 900; data < 1100; data++) {
        final one = jpeg(medium, data: data);
        expect(
          findJpegs(FileSource(CountingFile(one))),
          [(offset: 0, length: one.length)],
        );
      }
    });
  });

  group('a file that was made to be slow, or was overwritten,', () {
    final padding = Uint8List(300000)..fillRange(0, 300000, 0xFF);

    test('is given up on when there is nothing but padding', () {
      final source = CountingSource(joined([[0xFF, 0xD8], padding]));
      expect(JpegHeader.read(source, (offset: 0, length: source.length)), isNull);
      expect(source.looks, lessThan(3000));
    });

    test('is searched in a time that depends on its size only', () {
      for (final (what, bytes) in [
        ('empty JPEGs', joined(List.filled(50000, [0xFF, 0xD8, 0xFF, 0xD9]))),
        ('starts', joined(List.filled(50000, [0xFF, 0xD8, 0xFF, 0xE0, 0, 6]))),
        (
          'starts that all lead into the same padding',
          joined([
            for (var i = 0; i < 5000; i++)
              [0xFF, 0xD8, 0xFF, 0xE1, ...u16(30000 - i * 6)],
            padding,
          ]),
        ),
      ]) {
        final source = CountingSource(bytes);
        expect(findJpegs(source).length, lessThan(2000), reason: what);
        expect(source.looks, lessThan(20 * bytes.length), reason: what);
        final file = CountingFile(bytes);
        findJpegs(FileSource(file));
        expect(file.bytesRead, lessThan(20 * bytes.length), reason: what);
      }
    });

    test('is not taken for a photo that is turned, a million times over', () {
      const count = 2700;
      List<int> directory(List<int> field) =>
          [...u16(count), for (var i = 0; i < count; i++) ...field];
      final main = directory([
        ...[0x87, 0x69, 0, 4, 0, 0, 0, 1], // Where the exposure details are.
        ...u32(8 + 2 + count * 12),
      ]);
      final details = directory([0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 0, 0, 0]);
      final exif = joined(['MM\x00\x2A'.codeUnits, u32(8), main, details]);
      final source = CountingSource(jpeg(full, exif: exif));
      final header =
          JpegHeader.read(source, (offset: 0, length: source.length))!;
      expect(header.orientation, isNull);
      expect(source.looks, lessThan(10000));
    });
  });

  group('JpegHeader', () {
    JpegHeader? read(Uint8List bytes) =>
        JpegHeader.read(MemorySource(bytes), (offset: 0, length: bytes.length));

    test('reads the size', () {
      for (final kind in [0xC0, 0xC1, 0xC2]) {
        final header = read(jpeg(full, kind: kind))!;
        expect((header.width, header.height), full);
        expect(header.exif, isNull);
      }
      final wide = read(jpeg((65535, 1)))!;
      expect((wide.width, wide.height), (65535, 1));
    });

    test('knows the kinds that cannot be shown', () {
      for (var kind = 0xC3; kind <= 0xCF; kind++) {
        expect(read(jpeg(full, kind: kind)), isNull, reason: 'kind $kind');
      }
      expect(read(jpeg(full, bits: 12)), isNull);
      expect(read(jpeg((0, 100))), isNull);
      expect(read(jpeg((100, 0))), isNull);
    });

    test('reads how the picture is turned', () {
      for (final endian in [Endian.little, Endian.big]) {
        final exif = exifBlock(orientation: 6, endian: endian);
        expect(read(jpeg(full, exif: exif))!.exif!.orientation, 6);
      }
      expect(read(jpeg(full, exif: exifBlock()))!.exif!.orientation, isNull);
      final wrong = exifBlock(orientation: 9);
      expect(read(jpeg(full, exif: wrong))!.exif!.orientation, isNull);
    });

    test('is null when it does not fit where the JPEG should be', () {
      final source = MemorySource(jpeg(full));
      expect(JpegHeader.read(source, (offset: 0, length: 80)), isNotNull);
      expect(JpegHeader.read(source, (offset: 0, length: 79)), isNull);
      expect(JpegHeader.read(source, (offset: 0, length: 0)), isNull);
      expect(JpegHeader.read(source, (offset: 5, length: 400)), isNull);
    });
  });

  group('withOrientation', () {
    test('adds a note and leaves the picture as it is', () {
      final plain = jpeg(full);
      for (var orientation = 1; orientation <= 8; orientation++) {
        final turned = withOrientation(plain, orientation);
        expect(describe(turned), '6000x4000 turned $orientation');
        expect(turned.sublist(0, 2), plain.sublist(0, 2));
        expect(turned.sublist(turned.length - plain.length + 2),
            plain.sublist(2));
      }
    });
  });

  group('withEnd', () {
    final whole = jpeg(full);

    test('returns the very same bytes when nothing is missing', () {
      for (final behind in [0x00, 0xFF]) {
        for (final length in [0, 1, 2, 5000]) {
          final bytes = joined([whole, List.filled(length, behind)]);
          expect(withEnd(bytes), same(bytes), reason: '$length of $behind');
        }
      }
    });

    test('adds the marker that is missing and changes nothing else', () {
      // The last one of these ends with half of the marker.
      for (final lost in [2, 100, 1]) {
        final cut = Uint8List.sublistView(whole, 0, whole.length - lost);
        for (final filled in [cut, joined([cut, Uint8List(100000)])]) {
          expect(withEnd(filled), joined([filled, const [0xFF, 0xD9]]));
        }
      }
      expect(withEnd(Uint8List(0)), [0xFF, 0xD9]);
    });
  });
}
