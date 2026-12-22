import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'byte_source.dart';
import 'jpeg_scan.dart';
import 'raw_layout.dart';

/// Extracts the largest JPEG preview from [rawFile] in a background isolate.
///
/// Reads the preview itself and little else. Only a file that does not say
/// where its previews are is searched from end to end.
///
/// Returns null when the file holds no usable preview. Throws a
/// [FileSystemException] when it cannot be read.
Future<Uint8List?> extractPreview(File rawFile) =>
    _inBackground(rawFile.path, findPreview);

/// Extracts a small JPEG from [rawFile], big enough for a filmstrip or contact
/// sheet cell, in a background isolate. Reads as little of the file as it can.
///
/// Its longer side is at least [minSize] pixels, unless the file has nothing
/// that large.
///
/// Returns null when the file holds no usable preview. Throws a
/// [FileSystemException] when it cannot be read.
Future<Uint8List?> extractThumbnail(File rawFile, {int minSize = 320}) =>
    _inBackground(
      rawFile.path,
      (source) => findThumbnail(source, minSize: minSize),
    );

/// Does for a [jpg] what [extractThumbnail] does for a RAW file. Many cameras
/// put a smaller version of the photo behind it, which takes a fraction of the
/// time to read and to decode.
///
/// Returns null when there is none with a longer side of at least [minSize]
/// pixels. Throws a [FileSystemException] when the file cannot be read.
Future<Uint8List?> extractJpgThumbnail(File jpg, {int minSize = 320}) =>
    _inBackground(
      jpg.path,
      (source) => findJpgThumbnail(source, minSize: minSize),
    );

Future<Uint8List?> _inBackground(
  String path,
  Uint8List? Function(ByteSource source) find,
) =>
    Isolate.run(() {
      final file = File(path).openSync();
      try {
        return find(FileSource(file));
      } finally {
        file.closeSync();
      }
    });

/// What [extractPreview] returns for a file with the bytes of [source].
Uint8List? findPreview(ByteSource source) {
  final layout = RawLayout.read(source) ?? const RawLayout();
  var jpegs = _displayable(source, layout.previews);
  // Some older cameras do not say where the large preview is.
  if (!layout.isComplete && (jpegs.isEmpty || jpegs.last.longSide < 640)) {
    jpegs = _displayable(source, [
      for (final jpeg in jpegs) jpeg.range,
      ...findJpegs(source),
    ]);
  }
  return _read(source, jpegs.lastOrNull, layout.orientation);
}

/// What [extractThumbnail] returns for a file with the bytes of [source].
Uint8List? findThumbnail(ByteSource source, {required int minSize}) {
  final layout = RawLayout.read(source) ?? const RawLayout();
  var jpegs = _displayable(source, layout.previews);
  if (jpegs.isEmpty && !layout.isComplete) {
    jpegs = _displayable(source, findJpegs(source));
  }
  // Many cameras add one of 160 pixels with black bars, which will not do as
  // long as there is another.
  final wanted = max(minSize, 161);
  final jpeg = jpegs.where((jpeg) => jpeg.longSide >= wanted).firstOrNull;
  return _read(source, jpeg ?? jpegs.lastOrNull, layout.orientation);
}

/// What [extractJpgThumbnail] returns for a file with the bytes of [source].
Uint8List? findJpgThumbnail(ByteSource source, {required int minSize}) {
  final photo = JpegHeader.read(source, (offset: 0, length: source.length));
  // Cameras store photos lying down. One that stands was turned by other
  // software, which may have left the smaller version as it was.
  if (photo == null || photo.height > photo.width) return null;
  final orientation = photo.exif?.orientation;

  /// Whether [small] still looks like the photo: turned the same way, not from
  /// before it was cropped, and without black bars.
  bool matches(JpegHeader small) {
    final own = small.exif?.orientation;
    final shape = photo.width / photo.height;
    return (own == null || own == (orientation ?? 1)) &&
        (small.width / small.height / shape - 1).abs() < 0.02;
  }

  final jpeg = _displayable(source, photo.smallerVersions)
      .where((jpeg) => jpeg.longSide >= minSize && matches(jpeg.header))
      .firstOrNull;
  return _read(source, jpeg, orientation);
}

class _Jpeg {
  const _Jpeg(this.range, this.header);

  final ByteRange range;
  final JpegHeader header;

  int get longSide => max(header.width, header.height);
  int get pixels => header.width * header.height;
}

/// More than any embedded preview takes, even at 100 megapixels.
const _maxPreviewBytes = 128 * 1024 * 1024;

/// The [ranges] that hold a JPEG that can be shown, from the smallest picture
/// to the largest.
List<_Jpeg> _displayable(ByteSource source, Iterable<ByteRange> ranges) => [
      for (final range in ranges.toSet())
        if (range.length <= _maxPreviewBytes &&
            range.offset <= source.length - range.length)
          if (JpegHeader.read(source, range) case final header?)
            _Jpeg(range, header),
    ]..sort((a, b) {
        final byPixels = a.pixels.compareTo(b.pixels);
        return byPixels != 0
            ? byPixels
            : a.range.length.compareTo(b.range.length);
      });

/// Reads [jpeg], adding the [orientation] of the photo unless it has one.
Uint8List? _read(ByteSource source, _Jpeg? jpeg, int? orientation) {
  if (jpeg == null) return null;
  final bytes = source.read(jpeg.range.offset, jpeg.range.length)!;
  final header = jpeg.header;
  if (orientation == null || header.exif?.orientation != null) return bytes;
  // From 5 on it means a quarter turn. A preview that is taller than wide has
  // had that already.
  final isTurned = orientation >= 5 && header.height > header.width;
  return orientation == 1 || isTurned
      ? bytes
      : withOrientation(bytes, orientation);
}
