import 'dart:math';
import 'dart:typed_data';

import 'byte_source.dart';
import 'tiff_ifd.dart';

/// What the start of a JPEG says about its picture.
class JpegHeader {
  const JpegHeader._(this.width, this.height, this.exif, this._others);

  /// Reads the header of the JPEG that fills [range].
  ///
  /// Null when there is none, or when it is of a kind that cannot be shown.
  /// RAW files often keep their sensor data as lossless JPEG, which looks the
  /// same from the outside and is the largest JPEG in the file.
  static JpegHeader? read(ByteSource source, ByteRange range) {
    Tiff? exif;
    Tiff? others;
    for (final segment in _segments(source, range.offset).take(_maxSegments)) {
      switch (segment.marker) {
        case 0xE1:
          exif ??= _named('Exif\x00\x00', source, segment);
        case 0xE2:
          others ??= _named('MPF\x00', source, segment);
        case 0xC0 || 0xC1 || 0xC2:
          final frame = source.read(segment.offset + 4, 5);
          final end = segment.offset + 9 - range.offset;
          if (frame == null || frame[0] != 8 || end > range.length) return null;
          final height = frame[1] << 8 | frame[2];
          final width = frame[3] << 8 | frame[4];
          if (width == 0 || height == 0) return null;
          return JpegHeader._(width, height, exif, others);
        case 0xC4 || 0xCC:
          continue; // Tables, which are numbered among the kinds of picture.
        case <= 0xDA:
          return null;
      }
    }
    return null;
  }

  /// The TIFF structure in [segment], or null when it does not go by [name].
  static Tiff? _named(String name, ByteSource source, _Segment segment) {
    final start = source.read(segment.offset + 4, name.length);
    return start != null && String.fromCharCodes(start) == name
        ? Tiff.open(source, segment.offset + 4 + name.length)
        : null;
  }

  static const _maxSegments = 512;

  /// Size as stored, before any rotation.
  final int width;
  final int height;

  /// The exposure details that the JPEG carries, or null.
  final Tiff? exif;

  /// Size on screen. Orientations from 5 on include a quarter turn.
  int get displayWidth => _isTurned ? height : width;
  int get displayHeight => _isTurned ? width : height;
  bool get _isTurned => (exif?.orientation ?? 1) >= 5;

  /// The list of pictures that follow this one in the same file, or null.
  final Tiff? _others;

  /// Where the file should have smaller versions of the picture. Many cameras
  /// add one or two to their JPGs (CIPA DC-007, the Multi-Picture Format).
  Iterable<ByteRange> get smallerVersions sync* {
    final others = _others;
    final list = others?.directory(others.first)?.location(0xB002);
    if (others == null || list == null) return;
    for (var at = 0; at < min(list.length, _maxOthers * 16); at += 16) {
      final entry = others.source.read(list.offset + at, 16);
      if (entry == null) return;
      final fields = ByteData.sublistView(entry);
      int field(int at) => fields.getUint32(at, others.endian);
      // Other kinds are the parts of a panorama and maps of the brightness.
      const smaller = 1;
      if (field(0) >> 16 & 0xFF != smaller) continue;
      yield (offset: others.base + field(8), length: field(4));
    }
  }

  static const _maxOthers = 16;
}

/// Adds a note to [jpeg] that tells every decoder to turn it by [orientation],
/// for a JPEG that has no such note yet.
Uint8List withOrientation(Uint8List jpeg, int orientation) {
  final note = [
    0xFF, 0xE1, 0x00, 0x22, // An EXIF segment of 34 bytes:
    0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // its name,
    0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08, // a TIFF header,
    0x00, 0x01, // and a directory with one field, the orientation.
    0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x00, orientation, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00,
  ];
  return Uint8List(jpeg.length + note.length)
    ..setRange(0, 2, jpeg)
    ..setAll(2, note)
    ..setRange(2 + note.length, jpeg.length + note.length, jpeg, 2);
}

/// Looks for complete JPEGs of any kind by going through every byte of
/// [source]. JPEGs inside another one, such as its thumbnail, are left out.
List<ByteRange> findJpegs(ByteSource source) {
  final found = <ByteRange>[];
  // Sensor data can look like the start of a JPEG by chance, and following
  // such a start is wasted effort. A damaged file could be nothing but starts,
  // so there is a limit to how much gets wasted.
  var patience = 8 * source.length;
  var at = 0;
  while (patience > 0) {
    final start = _findMarker(source, at, (marker) => marker == 0xD8);
    if (start == null) break;
    _Segment? last;
    for (final segment in _segments(source, start)) {
      last = segment;
    }
    if (last?.marker == 0xD9) {
      at = last!.offset + 2;
      found.add((offset: start, length: at - start));
    } else {
      at = start + 2;
      // After a scan header (0xDA) comes picture data without a length, which
      // was read up to the point where it broke off.
      final end = last?.marker == 0xDA ? source.length : last?.offset ?? at;
      patience -= end - start + 64;
    }
  }
  return found;
}

typedef _Segment = ({int marker, int offset});

/// The segments of the JPEG at [offset], in order. Ends with the end marker
/// (0xD9) when the JPEG is complete, and early when it is damaged.
Iterable<_Segment> _segments(ByteSource source, int offset) sync* {
  final start = source.read(offset, 2);
  if (start == null || start[0] != 0xFF || start[1] != 0xD8) return;
  var at = offset + 2;
  while (true) {
    final head = source.read(at, 2);
    if (head == null || head[0] != 0xFF) return;
    final marker = head[1];
    if (marker == 0xFF) {
      at++; // Padding before the marker.
      continue;
    }
    final known = marker >= 0xC0 && marker <= 0xCF ||
        marker >= 0xD9 && marker <= 0xEF ||
        marker == 0xFE;
    if (!known) return;
    yield (marker: marker, offset: at);
    if (marker == 0xD9) return;

    final size = source.read(at + 2, 2);
    if (size == null) return;
    final length = size[0] << 8 | size[1];
    if (length < 2) return;
    at += 2 + length;
    if (marker == 0xDA) {
      // Picture data runs until the next marker other than a restart. A 0xFF
      // that belongs to the data is followed by a zero.
      final next = _findMarker(
        source,
        at,
        (marker) =>
            marker != 0 && marker != 0xFF && (marker < 0xD0 || marker > 0xD7),
      );
      if (next == null) return;
      at = next;
    }
  }
}

/// The first offset from [at] on where 0xFF is followed by a byte that
/// [wanted] accepts, or null.
int? _findMarker(ByteSource source, int at, bool Function(int marker) wanted) {
  while (at < source.length - 1) {
    final bytes = source.read(at, min(256 * 1024, source.length - at))!;
    for (var i = 0; i < bytes.length - 1; i++) {
      if (bytes[i] == 0xFF && wanted(bytes[i + 1])) return at + i;
    }
    at += bytes.length - 1;
  }
  return null;
}
