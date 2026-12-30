import 'dart:math';
import 'dart:typed_data';

import 'byte_source.dart';

/// A TIFF structure: the container of most RAW formats, and of the exposure
/// details inside a JPEG.
///
/// It is a set of directories (IFDs) that point at each other. Offsets in it
/// count from [base], where its header is, unless a maker decided otherwise.
class Tiff {
  const Tiff(
    this.source, {
    required this.base,
    required this.endian,
    this.first = 0,
  });

  /// The TIFF structure whose header is at [base], or null when there is none.
  ///
  /// The number after the byte order is not checked: Olympus and Panasonic
  /// each have their own, and it says nothing else.
  static Tiff? open(ByteSource source, [int base = 0]) {
    final endian = byteOrderAt(source, base);
    final header = source.read(base, 8);
    if (endian == null || header == null) return null;
    return Tiff(
      source,
      base: base,
      endian: endian,
      first: ByteData.sublistView(header).getUint32(4, endian),
    );
  }

  /// The byte order that the `II` or `MM` at [offset] stands for, or null.
  static Endian? byteOrderAt(ByteSource source, int offset) {
    final mark = source.read(offset, 2);
    if (mark == null || mark[0] != mark[1]) return null;
    return switch (mark[0]) {
      0x49 => Endian.little,
      0x4D => Endian.big,
      _ => null,
    };
  }

  /// More than any camera writes. A damaged file can point at thousands.
  static const _maxDirectories = 32;

  final ByteSource source;
  final int base;
  final Endian endian;

  /// Offset of the main directory.
  final int first;

  /// The directory at [offset], or null when there is none. A null [offset] is
  /// a pointer that was missing.
  TiffDirectory? directory(int? offset) =>
      offset == null || offset == 0 ? null : TiffDirectory._read(this, offset);

  /// Every directory, the main one first: those chained to it, and the
  /// sub-directories of each. Read only as far as the caller looks.
  Iterable<TiffDirectory> get directories sync* {
    final pending = [first];
    // A damaged file can point back at a directory that was read before.
    final seen = <int>{};
    for (var i = 0; i < pending.length && seen.length < _maxDirectories; i++) {
      if (!seen.add(pending[i])) continue;
      final found = directory(pending[i]);
      if (found == null) continue;
      yield found;
      pending
        ..addAll(found.integers(0x014A, max: 16))
        ..add(found.next);
    }
  }

  /// The directories with the exposure details: the one meant for them, then
  /// the main one, where some cameras put a few.
  List<TiffDirectory> get exif {
    final main = directory(first);
    return [?directory(main?.integer(0x8769)), ?main];
  }

  /// How to turn the picture for display, numbered 1 to 8 as in EXIF, 1 being
  /// upright already. Null when that is not recorded.
  ///
  /// Takes a number of any type, because it is the app that passes it on from a
  /// RAW file to its preview. For a JPEG it is up to the decoder.
  int? get orientation {
    final value = directory(first)?.integer(0x0112);
    return value == null || value < 1 || value > 8 ? null : value;
  }
}

typedef _Field = ({int type, int offset, int length});

/// One TIFF directory: a table of numbered fields.
class TiffDirectory {
  TiffDirectory._(this._tiff, this._fields, this.next);

  static TiffDirectory? _read(Tiff tiff, int offset) {
    final source = tiff.source;
    final start = tiff.base + offset + 2;
    final head = source.read(start - 2, 2);
    if (head == null) return null;
    final count = ByteData.sublistView(head).getUint16(0, tiff.endian);
    if (count > _maxFields) return null;
    // A file that was cut short still has the fields before the cut.
    final size = min(count, (source.length - start) ~/ 12) * 12;
    final table = ByteData.sublistView(source.read(start, size)!);

    final fields = <int, _Field>{};
    for (var at = 0; at < size; at += 12) {
      final type = table.getUint16(at + 2, tiff.endian);
      final length =
          table.getUint32(at + 4, tiff.endian) * (_typeSizes[type] ?? 0);
      if (length == 0) continue;
      fields[table.getUint16(at, tiff.endian)] = (
        type: type,
        // A value of up to four bytes sits where its offset would be.
        offset: length <= 4
            ? start + at + 8
            : tiff.base + table.getUint32(at + 8, tiff.endian),
        length: length,
      );
    }

    final next = source.read(start + count * 12, 4);
    return TiffDirectory._(
      tiff,
      fields,
      next == null ? 0 : ByteData.sublistView(next).getUint32(0, tiff.endian),
    );
  }

  static const _maxFields = 4096;

  static const _typeSizes = {
    1: 1, // byte
    2: 1, // text
    3: 2, // short
    4: 4, // long
    5: 8, // fraction
    6: 1, // signed byte
    7: 1, // anything
    8: 2, // signed short
    9: 4, // signed long
    10: 8, // signed fraction
    13: 4, // directory offset
  };

  final Tiff _tiff;
  final Map<int, _Field> _fields;

  /// Offset of the next directory in the chain, or 0.
  final int next;

  /// Where the value of [tag] sits in the file, or null without that field.
  ByteRange? location(int tag) {
    final field = _fields[tag];
    return field == null ? null : (offset: field.offset, length: field.length);
  }

  /// The whole number at [index] in [tag], or null when there is none.
  int? integer(int tag, [int index = 0]) {
    final value = _value(tag, index);
    if (value == null) return null;
    return switch (_fields[tag]!.type) {
      1 || 7 => value.getUint8(0),
      3 => value.getUint16(0, _tiff.endian),
      4 || 13 => value.getUint32(0, _tiff.endian),
      6 => value.getInt8(0),
      8 => value.getInt16(0, _tiff.endian),
      9 => value.getInt32(0, _tiff.endian),
      _ => null,
    };
  }

  /// The first [max] whole numbers in [tag], or as many as there are.
  List<int> integers(int tag, {required int max}) => [
        for (var i = 0; i < max; i++) ?integer(tag, i),
      ];

  /// The numerator and the (always positive) denominator in [tag]. Null when
  /// there is none, or when it divides by zero, which is how cameras write
  /// that they do not know.
  (int, int)? fraction(int tag) {
    final value = _value(tag, 0);
    if (value == null) return null;
    final (numerator, denominator) = switch (_fields[tag]!.type) {
      5 => (value.getUint32(0, _tiff.endian), value.getUint32(4, _tiff.endian)),
      10 => (value.getInt32(0, _tiff.endian), value.getInt32(4, _tiff.endian)),
      _ => (0, 0),
    };
    if (denominator == 0) return null;
    return denominator < 0
        ? (-numerator, -denominator)
        : (numerator, denominator);
  }

  /// The text in [tag] without its padding, or null when there is none.
  String? text(int tag) {
    final field = _fields[tag];
    if (field == null || field.type != 2) return null;
    // Names and dates are short. The length in a damaged file can be anything.
    final bytes = _tiff.source.read(field.offset, min(field.length, 256));
    if (bytes == null) return null;
    final text =
        String.fromCharCodes(bytes.takeWhile((byte) => byte != 0)).trim();
    return text.isEmpty ? null : text;
  }

  ByteData? _value(int tag, int index) {
    final field = _fields[tag];
    if (field == null) return null;
    final size = _typeSizes[field.type]!;
    if ((index + 1) * size > field.length) return null;
    final bytes = _tiff.source.read(field.offset + index * size, size);
    return bytes == null ? null : ByteData.sublistView(bytes);
  }
}
