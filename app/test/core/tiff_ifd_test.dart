import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/raw_preview/byte_source.dart';
import 'package:photo_sorter/core/raw_preview/raw_preview_extractor.dart';
import 'package:photo_sorter/core/raw_preview/tiff_ifd.dart';

import 'raw_files.dart';

void main() {
  Uint8List? find(Uint8List bytes) => findPreview(MemorySource(bytes));
  TiffDirectory main(Uint8List bytes) =>
      Tiff.open(MemorySource(bytes))!.directories.first;

  group('a JPEG preview in a TIFF', () {
    Uint8List withJpeg(Uint8List jpeg, {Endian endian = Endian.little}) => tiff(
          Ifd({0x0201: Blob(jpeg), 0x0202: long(jpeg.length)}),
          endian: endian,
        );

    test('returns null for empty buffer', () {
      expect(find(Uint8List(0)), isNull);
    });

    test('returns null for non-TIFF data', () {
      expect(find(Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7])), isNull);
    });

    test('returns null for malformed (truncated) TIFF without throwing', () {
      // Valid 'II' header but truncated at 6 bytes
      expect(find(Uint8List.fromList([0x49, 0x49, 0x2A, 0, 8, 0])), isNull);
    });

    test('extracts JPEG from little-endian TIFF (0x0201/0x0202)', () {
      final preview = jpeg(medium);
      expect(find(withJpeg(preview)), preview);
    });

    test('extracts JPEG from big-endian TIFF (0x0201/0x0202)', () {
      final preview = jpeg(medium);
      expect(find(withJpeg(preview, endian: Endian.big)), preview);
    });

    test('returns null for TIFF with zero-offset JPEG entry', () {
      expect(find(tiff(Ifd({0x0201: long(0)}))), isNull);
      expect(find(tiff(Ifd({0x0201: long(0), 0x0202: long(9)}))), isNull);
    });

    test('never throws on any malformed structure', () {
      // Random bytes that look like TIFF header but are garbage
      for (final length in [8, 16, 32, 64, 128]) {
        final bytes = Uint8List.fromList([
          0x49,
          0x49,
          for (var i = 2; i < length; i++) (i * 37) % 256,
        ]);
        expect(find(bytes), isNull);
      }
    });
  });

  group('directories', () {
    /// The numbers that the directories in [bytes] carry, in order.
    List<int?> numbers(Uint8List bytes) => [
          for (final directory
              in Tiff.open(MemorySource(bytes))?.directories ??
                  const <TiffDirectory>[])
            directory.integer(1),
        ];

    test('include the chain and what is nested in it', () {
      Ifd numbered(int n, {List<Ifd>? nested, Ifd? next}) =>
          Ifd({1: long(n), 0x014A: ?nested}, next: next);
      final bytes = tiff(numbered(
        0,
        nested: [
          numbered(1),
          numbered(2, nested: [numbered(3)]),
        ],
        next: numbered(4, next: numbered(5)),
      ));
      final found = numbers(bytes);
      expect(found.first, 0);
      expect(found, unorderedEquals([0, 1, 2, 3, 4, 5]));
    });

    test('are read once, however they point at each other', () {
      final bytes = tiff(Ifd({1: long(7), 0x014A: long(8)}))
        ..setAll(8 + 2 + 2 * 12, u32(8, Endian.little));
      expect(numbers(bytes), [7]);
    });

    test('come in reasonable numbers', () {
      // A chain of directories without fields, six bytes each.
      final bytes = joined([
        'II*\x00'.codeUnits,
        for (var i = 1; i < 20000; i++) ...[
          u32(i * 6 + 2, Endian.little),
          u16(0),
        ],
      ]);
      expect(numbers(bytes).length, lessThan(100));
    });

    test('count offsets from where the TIFF starts', () {
      final inner = tiff(Ifd({0x0110: text('Inside another file')}));
      final source = MemorySource(joined([filler(50), inner]));
      expect(Tiff.open(source), isNull);
      final directory = Tiff.open(source, 50)!.directories.first;
      expect(directory.text(0x0110), 'Inside another file');
      expect(directory.location(0x0110)!.offset, greaterThan(50));
    });

    test('keep the fields before the point where the file ends', () {
      final bytes = tiff(Ifd({1: long(10), 2: long(20), 3: long(30)}));
      final cut = main(Uint8List.sublistView(bytes, 0, 8 + 2 + 2 * 12 + 5));
      expect(cut.integer(2), 20);
      expect(cut.integer(3), isNull);
      expect(cut.next, 0);
    });
  });

  group('fields', () {
    test('hold whole numbers of every kind', () {
      Value number(int type, int count, List<int> bytes) =>
          Value(type, count, (_, _) => bytes);
      final directory = main(tiff(
        Ifd({
          1: number(1, 2, [200, 7]),
          3: number(3, 2, [0xFF, 0xFE, 0, 9]),
          4: number(4, 1, [0xFF, 0xFF, 0xFF, 0xFE]),
          6: number(6, 1, [0xFE]),
          7: number(7, 1, [0xFE]),
          8: number(8, 1, [0xFF, 0xFE]),
          9: number(9, 1, [0xFF, 0xFF, 0xFF, 0xFE]),
          13: number(13, 3, [0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 3]),
          2: text('7'),
          5: fraction(7, 1),
          99: number(99, 1, [1, 2, 3, 4]),
        }),
        endian: Endian.big,
      ));
      expect(directory.integers(1, max: 9), [200, 7]);
      expect(directory.integers(3, max: 9), [65534, 9]);
      expect(directory.integer(4), 4294967294);
      expect(directory.integer(6), -2);
      expect(directory.integer(7), 254);
      expect(directory.integer(8), -2);
      expect(directory.integer(9), -2);
      expect(directory.integers(13, max: 2), [1, 2]);
      for (final tag in [2, 5, 99, 100]) {
        expect(directory.integer(tag), isNull, reason: 'tag $tag');
      }
    });

    test('hold fractions, unless they divide by zero', () {
      final directory = main(tiff(Ifd({
        1: fraction(1, 250),
        2: signedFraction(-2, 3),
        3: signedFraction(2, -3),
        4: fraction(0, 0),
        5: signedFraction(-1, 0),
        6: long(4),
        7: fraction(4294967295, 1),
      })));
      expect(directory.fraction(1), (1, 250));
      expect(directory.fraction(2), (-2, 3));
      expect(directory.fraction(3), (-2, 3));
      expect(directory.fraction(4), isNull);
      expect(directory.fraction(5), isNull);
      expect(directory.fraction(6), isNull);
      expect(directory.fraction(7), (4294967295, 1));
      expect(directory.fraction(8), isNull);
    });

    test('hold text without the padding around it', () {
      final directory = main(tiff(Ifd({
        1: text('X-T4            '),
        2: text('NIKON D750\x00\x00left over'),
        3: text('   '),
        4: text('Z7'),
        5: long(8),
        6: text('A' * 5000),
      })));
      expect(directory.text(1), 'X-T4');
      expect(directory.text(2), 'NIKON D750');
      expect(directory.text(3), isNull);
      expect(directory.text(4), 'Z7');
      expect(directory.text(5), isNull);
      expect(directory.text(6)!.length, lessThan(300));
      expect(directory.text(7), isNull);
    });
  });
}
