import 'dart:typed_data';

import 'bmff.dart';
import 'byte_source.dart';
import 'jpeg_scan.dart';
import 'tiff_ifd.dart';

/// Where a RAW file says its previews and exposure details are.
///
/// Every maker arranges them in its own way:
///
/// | | large previews | details |
/// |---|---|---|
/// | ARW, SRW, PEF | directories chained or nested in a TIFF | TIFF |
/// | NEF | the same; small ones in the maker note on older cameras | TIFF |
/// | CR2, DNG | the image data of a directory | TIFF |
/// | DNG by Leica | the same; in the maker note on some cameras | TIFF |
/// | RW2 | a field of the main directory | TIFF, more in the JPEG |
/// | ORF | the maker note | TIFF |
/// | RAF | named in the file header | in the JPEG |
/// | CR3 | a track, and a box of its own | boxes holding a TIFF |
class RawLayout {
  const RawLayout({
    this.orientation,
    this.exif = const [],
    this.previews = const [],
    this.isComplete = false,
  });

  /// Null when [source] is not a kind of RAW file that is known here.
  static RawLayout? read(ByteSource source) {
    final start = source.read(0, 16);
    if (start == null) return null;
    final name = String.fromCharCodes(start);
    if (name.startsWith('FUJIFILM')) return _fujifilm(source);
    if (name.startsWith('ftyp', 4)) return _canonCr3(source);
    final tiff = Tiff.open(source);
    return tiff == null ? null : _tiff(tiff);
  }

  /// How to turn the previews that do not say so themselves, numbered 1 to 8
  /// as in EXIF. Null when the file does not say either.
  final int? orientation;

  /// The directories to look in for exposure details, the best first.
  final List<TiffDirectory> exif;

  /// Where JPEGs should be, in no particular order. These are only claims:
  /// what is there can also be sensor data, or lie outside the file.
  final Iterable<ByteRange> previews;

  /// True when a preview missing from [previews] does not exist, so that there
  /// is no point in searching the rest of the file.
  final bool isComplete;
}

RawLayout _tiff(Tiff tiff) {
  final main = tiff.directory(tiff.first);
  final panasonic = main?.location(0x002E);
  final inside = panasonic == null
      ? null
      : JpegHeader.read(tiff.source, panasonic)?.exif;
  return RawLayout(
    orientation: tiff.orientation,
    exif: [...tiff.exif, ...?inside?.exif],
    previews: _tiffPreviews(tiff),
    // Only DNG has a version number. Its sensor data can be made of small
    // JPEGs, which a search would take for previews.
    isComplete: main?.location(0xC612) != null,
  );
}

Iterable<ByteRange> _tiffPreviews(Tiff tiff) sync* {
  for (final directory in tiff.directories) {
    yield* _rangeIn(tiff, directory, 0x0201, 0x0202);
    // Panasonic; the second one is the full size on newer cameras.
    for (final tag in const [0x002E, 0x0127]) {
      final jpeg = directory.location(tag);
      if (jpeg != null) yield jpeg;
    }

    // A directory whose image is one piece of JPEG data. In a DNG it can also
    // be a mask or a depth map, which the color tag tells apart.
    final compression = directory.integer(0x0103);
    final colors = directory.integer(0x0106);
    if ((compression == 6 || compression == 7) &&
        const [null, 1, 2, 6].contains(colors)) {
      if (directory.integer(0x0111, 1) == null) {
        yield* _rangeIn(tiff, directory, 0x0111, 0x0117);
      }
      if (directory.integer(0x0144, 1) == null) {
        yield* _rangeIn(tiff, directory, 0x0144, 0x0145);
      }
    }
  }
  yield* _makerNotePreviews(tiff);
}

/// The previews that only the maker note mentions. It is a private directory
/// inside the exposure details, and each maker starts it differently.
Iterable<ByteRange> _makerNotePreviews(Tiff tiff) sync* {
  final source = tiff.source;
  final note = tiff.exif.firstOrNull?.location(0x927C);
  final start = note == null ? null : source.read(note.offset, 16);
  if (note == null || start == null) return;
  final name = String.fromCharCodes(start);

  /// The maker note as a TIFF structure of its own, with offsets that count
  /// from its first byte and its byte order at [order].
  Tiff own(int order) => Tiff(
        source,
        base: note.offset,
        endian: Tiff.byteOrderAt(source, note.offset + order) ?? tiff.endian,
      );

  if (name.startsWith('OLYMP\x00')) {
    yield* _olympusPreview(tiff, note.offset - tiff.base + 8);
  } else if (name.startsWith('OLYMPUS\x00')) {
    yield* _olympusPreview(own(8), 12);
  } else if (name.startsWith('OM SYSTEM\x00')) {
    yield* _olympusPreview(own(12), 16);
  } else if (name.startsWith('AOC\x00')) {
    yield* _rangeIn(tiff, own(4).directory(6), 0x0004, 0x0003);
  } else if (name.startsWith('PENTAX \x00')) {
    yield* _rangeIn(tiff, own(8).directory(10), 0x0004, 0x0003);
  } else if (name.startsWith('LEICA\x00\x02\xFF')) {
    // The M (Typ 240), M Monochrom (Typ 246), S2 and S (Typ 006). The JPEG is
    // a field of its own.
    final jpeg = tiff.directory(note.offset - tiff.base + 8)?.location(0x0300);
    if (jpeg != null) yield jpeg;
  } else if (name.startsWith('Nikon\x00')) {
    final nikon = Tiff.open(source, note.offset + 10);
    if (nikon == null) return;
    final preview = nikon.directory(nikon.first)?.integer(0x0011);
    yield* _rangeIn(nikon, nikon.directory(preview), 0x0201, 0x0202);
  }
}

/// Olympus names its preview in the camera settings, a directory inside the
/// maker note, which itself is at [directory] in [tiff].
Iterable<ByteRange> _olympusPreview(Tiff tiff, int directory) {
  final note = tiff.directory(directory);
  final settings = note?.location(0x2020);
  if (settings == null) return const [];
  // Older cameras put the directory itself where newer ones have its offset.
  final offset = settings.length > 4
      ? settings.offset - tiff.base
      : note?.integer(0x2020);
  return _rangeIn(tiff, tiff.directory(offset), 0x0101, 0x0102);
}

/// The piece of the file whose offset in [tiff] and length are two fields of
/// [directory]. Empty when either is missing.
Iterable<ByteRange> _rangeIn(
  Tiff tiff,
  TiffDirectory? directory,
  int offsetTag,
  int lengthTag,
) {
  final offset = directory?.integer(offsetTag);
  final length = directory?.integer(lengthTag);
  if (offset == null || length == null) return const [];
  return [(offset: tiff.base + offset, length: length)];
}

/// Fujifilm RAF: a header that says where one ordinary JPEG is. All the
/// details, rotation included, are in there.
RawLayout _fujifilm(ByteSource source) {
  final header = source.read(84, 8);
  if (header == null) return const RawLayout();
  final fields = ByteData.sublistView(header);
  final jpeg = (offset: fields.getUint32(0), length: fields.getUint32(4));
  return RawLayout(
    exif: JpegHeader.read(source, jpeg)?.exif?.exif ?? const [],
    previews: [jpeg],
  );
}

/// Canon CR3: boxes, as in a video file. The full-size preview is the first
/// track. Two smaller ones and the details have boxes that are Canon's own.
RawLayout _canonCr3(ByteSource source) {
  final file = Box.file(source);
  final canon = file.find(const ['moov', '85c0b687820f11e08111f4ce462b6a48']);
  Tiff? details(String name) {
    final box = canon?.find([name]);
    return box == null ? null : Tiff.open(source, box.offset);
  }

  final main = details('CMT1');
  return RawLayout(
    orientation: main?.orientation,
    exif: [...?details('CMT2')?.exif, ...?main?.exif],
    previews: [
      ?_firstSample(
        file.find(const ['moov', 'trak', 'mdia', 'minf', 'stbl']),
      ),
      ?_boxedJpeg(
        file
            .find(const ['eaf42b5e1c984b88b9fbb7dc406e4d16'])
            ?.find(const ['PRVW'], skip: 8),
        lengthAt: 12,
      ),
      ?_boxedJpeg(canon?.find(const ['THMB']), lengthAt: 8),
    ],
  );
}

/// The first sample of the track that the sample table [table] describes.
ByteRange? _firstSample(Box? table) {
  final sizes = table?.find(const ['stsz']);
  final offset = table?.find(const ['co64'])?.uint64(8) ??
      table?.find(const ['stco'])?.uint32(8);
  // One size for all samples, or zero and then a list of sizes.
  final shared = sizes?.uint32(4);
  final length = shared == 0 ? sizes?.uint32(12) : shared;
  return offset == null || length == null
      ? null
      : (offset: offset, length: length);
}

/// The JPEG that starts 16 bytes into [box], after a few fields.
ByteRange? _boxedJpeg(Box? box, {required int lengthAt}) {
  final length = box?.uint32(lengthAt);
  return box == null || length == null
      ? null
      : (offset: box.offset + 16, length: length);
}
