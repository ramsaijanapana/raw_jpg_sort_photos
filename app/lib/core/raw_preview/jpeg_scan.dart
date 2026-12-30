import 'dart:math';
import 'dart:typed_data';

import 'byte_source.dart';
import 'tiff_ifd.dart';

/// What the start of a JPEG says about its picture.
class JpegHeader {
  JpegHeader._(this._source, this.width, this.height, this._exif, this._others);

  /// Reads the header of the JPEG that fills [range].
  ///
  /// Null when there is none, or when it is of a kind that cannot be shown.
  /// RAW files often keep their sensor data as lossless JPEG, which looks the
  /// same from the outside and is the largest JPEG in the file.
  static JpegHeader? read(ByteSource source, ByteRange range) {
    ByteRange? exif;
    ByteRange? others;
    for (final segment in _segments(source, range.offset).take(_maxSegments)) {
      switch (segment.marker) {
        case 0xE1:
          // A byte of any value follows the name.
          exif ??= _contents('Exif\x00', source, segment, padding: 1);
        case 0xE2:
          others ??= _contents('MPF\x00', source, segment);
        case 0xC0 || 0xC1 || 0xC2:
          final frame = source.read(segment.offset + 4, 5);
          final end = segment.offset + 9 - range.offset;
          if (frame == null || frame[0] != 8 || end > range.length) return null;
          final height = frame[1] << 8 | frame[2];
          final width = frame[3] << 8 | frame[4];
          if (width == 0 || height == 0) return null;
          return JpegHeader._(source, width, height, exif, others);
        case 0xC4 || 0xCC:
          continue; // Tables, which are numbered among the kinds of picture.
        case <= 0xDA:
          return null;
      }
    }
    return null;
  }

  /// What is in [segment] behind its [name] and the [padding] of that, or null
  /// when it goes by another name or there is nothing.
  static ByteRange? _contents(
    String name,
    ByteSource source,
    _Segment segment, {
    int padding = 0,
  }) {
    final head = source.read(segment.offset + 2, 2 + name.length);
    if (head == null || String.fromCharCodes(head, 2) != name) return null;
    final skipped = head.length + padding;
    final length = (head[0] << 8 | head[1]) - skipped;
    return length > 0
        ? (offset: segment.offset + 2 + skipped, length: length)
        : null;
  }

  static const _maxSegments = 512;

  final ByteSource _source;

  /// Size as stored, before any rotation.
  final int width;
  final int height;

  /// Where the exposure details are, or null.
  final ByteRange? _exif;

  /// Where the list of pictures that follow this one in the same file is, or
  /// null.
  final ByteRange? _others;

  /// The exposure details that the JPEG carries, or null.
  late final Tiff? exif = _tiffAt(_exif);

  Tiff? _tiffAt(ByteRange? range) =>
      range == null ? null : Tiff.open(_source, range.offset);

  /// How the decoder turns the picture for display, numbered 1 to 8 as in EXIF.
  /// Null when the JPEG says nothing about it that the decoder understands.
  late final int? orientation = _readOrientation();

  /// Size on screen. Orientations from 5 on include a quarter turn.
  int get displayWidth => _isTurned ? height : width;
  int get displayHeight => _isTurned ? width : height;
  bool get _isTurned => (orientation ?? 1) >= 5;

  /// Follows the rules of the decoder to the letter, which are stricter than
  /// those of [Tiff.orientation]. Where the app expects a turn that the decoder
  /// does not make, or the other way round, the photo comes out squeezed.
  int? _readOrientation() {
    final (exif, range) = (this.exif, _exif);
    if (exif == null || range == null) return null;
    final end = range.offset + range.length;
    // More fields than any camera writes. A damaged block can hold thousands
    // that all point to thousands of others.
    var patience = 1000;

    /// The first valid answer in the directory at [offset], or in the one with
    /// the exposure details that the [main] one points to.
    int? lookIn(int offset, {bool main = false}) {
      final start = exif.base + offset + 2;
      final count = start > end ? null : _source.read(start - 2, 2);
      if (count == null) return null;
      final fields = ByteData.sublistView(count).getUint16(0, exif.endian);
      for (var i = 0; i < fields && patience-- > 0; i++) {
        final at = start + i * 12;
        final bytes = at + 12 > end ? null : _source.read(at, 12);
        if (bytes == null) return null;
        final field = ByteData.sublistView(bytes);
        // Counts only as a single number of just the right type.
        if (field.getUint32(4, exif.endian) != 1) continue;
        final found = switch ((
          field.getUint16(0, exif.endian),
          field.getUint16(2, exif.endian),
        )) {
          (0x0112, 3) => field.getUint16(8, exif.endian),
          (0x8769, 4) when main => lookIn(field.getUint32(8, exif.endian)),
          _ => null,
        };
        if (found != null && found >= 1 && found <= 8) return found;
      }
      return null;
    }

    return lookIn(exif.first, main: true);
  }

  /// Where the file should have smaller versions of the picture. Many cameras
  /// add one or two to their JPGs (CIPA DC-007, the Multi-Picture Format).
  Iterable<ByteRange> get smallerVersions sync* {
    final others = _tiffAt(_others);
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

/// [jpeg] with an end marker, without which the decoder shows nothing at all of
/// it. A photo that was only copied in part has none, and some RAW files leave
/// it out of the length of a preview.
///
/// Returns [jpeg] itself when nothing is missing.
Uint8List withEnd(Uint8List jpeg) {
  // Cameras fill the space behind it with one of these, up to this much.
  final least = max(2, jpeg.length - 64 * 1024);
  var end = jpeg.length;
  while (end > least && (jpeg[end - 1] == 0x00 || jpeg[end - 1] == 0xFF)) {
    end--;
  }
  if (end >= 2 && jpeg[end - 2] == 0xFF && jpeg[end - 1] == 0xD9) return jpeg;
  return Uint8List(jpeg.length + 2)
    ..setRange(0, jpeg.length, jpeg)
    ..setAll(jpeg.length, const [0xFF, 0xD9]);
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
  while (patience > 0 && found.length < _maxJpegs) {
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
      patience -= end - start + _maxPadding;
    }
  }
  return found;
}

/// More than any RAW file holds, even with sensor data in hundreds of tiles. A
/// damaged one can be nothing but empty JPEGs.
const _maxJpegs = 1000;

/// More bytes of padding than any JPEG has. A damaged one can be nothing else.
const _maxPadding = 1000;

typedef _Segment = ({int marker, int offset});

/// The segments of the JPEG at [offset], in order. Ends with the end marker
/// (0xD9) when the JPEG is complete, and early when it is damaged.
Iterable<_Segment> _segments(ByteSource source, int offset) sync* {
  final start = source.read(offset, 2);
  if (start == null || start[0] != 0xFF || start[1] != 0xD8) return;
  var at = offset + 2;
  var padding = 0;
  while (padding < _maxPadding) {
    final head = source.read(at, 2);
    if (head == null || head[0] != 0xFF) return;
    final marker = head[1];
    if (marker == 0xFF) {
      padding++;
      at++;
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
  // Starts with a small piece, because the search may be over soon and begin
  // anew right behind that place, any number of times.
  for (var size = 1024;
      at < source.length - 1;
      size = min(4 * size, 256 * 1024)) {
    final bytes = source.read(at, min(size, source.length - at))!;
    for (var i = 0; i < bytes.length - 1; i++) {
      if (bytes[i] == 0xFF && wanted(bytes[i + 1])) return at + i;
    }
    at += bytes.length - 1;
  }
  return null;
}
