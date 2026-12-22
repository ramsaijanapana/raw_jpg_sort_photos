import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/raw_preview/bmff.dart';
import 'package:photo_sorter/core/raw_preview/byte_source.dart';

import 'raw_files.dart';

void main() {
  Box file(List<List<int>> parts) =>
      Box.file(MemorySource(joined(parts)));

  test('finds a box inside others by name', () {
    final root = file([
      box('ftyp', [Uint8List(8)]),
      box('moov', [
        box('mvhd', [Uint8List(20)]),
        box('trak', [
          box('stsz', [u32(7), u32(1234), hex('0000000200000003')]),
        ]),
      ]),
    ]);
    final sizes = root.find(const ['moov', 'trak', 'stsz']);
    expect(sizes!.type, 'stsz');
    expect(sizes.uint32(0), 7);
    expect(sizes.uint32(4), 1234);
    expect(sizes.uint64(8), 0x200000003);
    expect(sizes.uint32(1000), isNull);
    expect(root.find(const ['moov', 'stsz']), isNull);
    expect(root.find(const ['moov', 'trak', 'stco']), isNull);
  });

  test('looks no further than the end of the box around it', () {
    final root = file([
      box('moov', [
        box('free', [Uint8List(4)]),
      ]),
      box('mdat', [Uint8List(4)]),
    ]);
    expect(root.find(const ['mdat']), isNotNull);
    expect(root.find(const ['moov', 'mdat']), isNull);
  });

  test('names a maker’s own box by its id', () {
    const id = '85c0b687820f11e08111f4ce462b6a48';
    final root = file([
      box('uuid', [
        hex(id),
        box('CMT1', ['II'.codeUnits]),
      ]),
    ]);
    expect(root.find(const ['uuid']), isNull);
    expect(root.find(const [id, 'CMT1']), isNotNull);
  });

  test('understands 64-bit and open sizes', () {
    final root = file([
      [...u32(1), ...'wide'.codeUnits, ...hex('0000000000000018')],
      Uint8List(8),
      [...u32(0), ...'last'.codeUnits],
      box('data', [u32(42)]),
    ]);
    expect(root.find(const ['wide']), isNotNull);
    expect(root.find(const ['last', 'data'])!.uint32(0), 42);
  });

  test('reads what is left of a box that was cut short', () {
    final whole = box('moov', [
      box('data', [u32(42)]),
      box('free', [Uint8List(100)]),
    ]);
    final root = file([whole.sublist(0, 40)]);
    expect(root.find(const ['moov', 'data'])!.uint32(0), 42);
    expect(root.find(const ['moov', 'free']), isNotNull);
  });

  test('stops at sizes that cannot be', () {
    for (final size in [2, 7]) {
      final root = file([
        [...u32(size), ...'moov'.codeUnits],
        box('data', [u32(42)]),
      ]);
      expect(root.find(const ['moov']), isNull);
      expect(root.find(const ['data']), isNull);
    }
    for (final size in ['ffffffffffffffff', '0000000000000000']) {
      final root = file([
        [...u32(1), ...'moov'.codeUnits, ...hex(size)],
        box('data', [u32(42)]),
      ]);
      expect(root.find(const ['data']), isNull);
    }
    expect(file([hex('00000008')]).find(const ['moov']), isNull);
  });
}
