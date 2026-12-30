// Small files laid out the way each camera maker lays out its RAW format, so
// that the readers can be tested without keeping photos in the repository.
//
// The JPEGs in them have a real header and nothing but filler behind it. Their
// pixel size tells them apart.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const full = (6000, 4000);
const medium = (1616, 1080);

/// The thumbnail that most cameras add, with black bars above and below.
const thumb = (160, 120);

// ---------------------------------------------------------------------------
// JPEG
// ---------------------------------------------------------------------------

/// A JPEG that says its picture has this [size]. Larger pictures take more
/// bytes, unless [data] says how many.
///
/// [kind] is the frame marker: 0xC0 for ordinary JPEGs, 0xC3 for the lossless
/// kind that holds sensor data.
Uint8List jpeg(
  (int, int) size, {
  int kind = 0xC0,
  int bits = 8,
  Uint8List? exif,
  int? data,
}) {
  final (width, height) = size;
  return joined([
    [0xFF, 0xD8],
    if (exif != null) ...[
      [0xFF, 0xE1, ...u16(exif.length + 8)],
      'Exif\x00\x00'.codeUnits,
      exif,
    ],
    [0xFF, 0xDB, 0x00, 0x43, 0x00, ...List.filled(64, 1)],
    [0xFF, kind, 0x00, 0x11, bits, ...u16(height), ...u16(width), 0x03],
    [0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01],
    [0xFF, 0xDA, 0x00, 0x0C, 0x03],
    [0x01, 0x00, 0x02, 0x11, 0x03, 0x11, 0x00, 0x3F, 0x00],
    // Picture data can hold 0xFF as long as a zero follows.
    [0xFF, 0x00],
    List.filled(data ?? width * height ~/ 10000, 0x55),
    [0xFF, 0x00],
    [0xFF, 0xD9],
  ]);
}

/// A JPEG that can really be decoded: [width] by [height] pixels of gray, with
/// the [shade] (0 to 255) of each block of 8 by 8 pixels given by its column
/// and row.
Uint8List grayJpeg(
  int width,
  int height,
  int Function(int column, int row) shade, {
  Uint8List? exif,
}) {
  final out = BytesBuilder();
  var bits = 0;
  var count = 0;
  void write(int value, int length) {
    for (var i = length - 1; i >= 0; i--) {
      bits = bits << 1 | (value >> i & 1);
      if (++count < 8) continue;
      out.addByte(bits);
      if (bits == 0xFF) out.addByte(0);
      bits = count = 0;
    }
  }

  // Each block holds only its average, as the difference to the one before.
  var last = 0;
  for (var row = 0; row < (height + 7) ~/ 8; row++) {
    for (var column = 0; column < (width + 7) ~/ 8; column++) {
      final average = shade(column, row) - 128;
      final change = average - last;
      last = average;
      final size = change.abs().bitLength;
      write(size, 4);
      write(change < 0 ? change + (1 << size) - 1 : change, size);
      write(0, 1); // No detail.
    }
  }
  if (count > 0) write(0xFF, 8 - count);

  return joined([
    [0xFF, 0xD8],
    if (exif != null) ...[
      [0xFF, 0xE1, ...u16(exif.length + 8)],
      'Exif\x00\x00'.codeUnits,
      exif,
    ],
    [0xFF, 0xDB, 0x00, 0x43, 0x00, ...List.filled(64, 8)],
    [0xFF, 0xC0, 0x00, 0x0B, 8, ...u16(height), ...u16(width), 1, 1, 0x11, 0],
    // Nine sizes of change with codes of four bits, and one code for "no
    // detail" of a single bit.
    [0xFF, 0xC4, 0x00, 0x1C, 0x00, 0, 0, 0, 9, ...Uint8List(12)],
    [0, 1, 2, 3, 4, 5, 6, 7, 8],
    [0xFF, 0xC4, 0x00, 0x14, 0x10, 1, ...Uint8List(15), 0],
    [0xFF, 0xDA, 0x00, 0x08, 1, 1, 0x00, 0, 0x3F, 0],
    out.takeBytes(),
    [0xFF, 0xD9],
  ]);
}

/// The kinds of picture that can follow the one in a JPG.
const smallerVersion = 0x010002;
const partOfPanorama = 0x020001;
const brightnessMap = 0x050000;

/// A JPG as it comes from the camera: [photo] with a list of the pictures that
/// [others] puts behind it, each with its kind. Their offsets count from the
/// start of the list.
Uint8List cameraJpg(
  Uint8List photo,
  List<(int kind, Uint8List jpeg)> others, {
  Endian endian = Endian.little,
}) {
  // The list goes behind the exposure details, if there are any.
  final at = photo[3] == 0xE1 ? 4 + (photo[4] << 8 | photo[5]) : 2;

  Uint8List segment(int next) {
    final entries = BytesBuilder()
      ..add(u32(0x20030000, endian))
      ..add(u32(next, endian))
      ..add(Uint8List(8));
    for (final (kind, jpeg) in others) {
      entries
        // The flags in the first five bits say that it belongs to the photo.
        ..add(u32(0x40000000 | kind, endian))
        ..add(u32(jpeg.length, endian))
        ..add(u32(next - at - 8, endian))
        ..add(Uint8List(4));
      next += jpeg.length;
    }
    final list = tiff(
      Ifd({
        0xB000: data('0100'.codeUnits),
        0xB001: long(others.length + 1),
        0xB002: data(entries.takeBytes()),
      }),
      endian: endian,
    );
    return joined([
      [0xFF, 0xE2, ...u16(list.length + 6)],
      'MPF\x00'.codeUnits,
      list,
    ]);
  }

  return joined([
    Uint8List.sublistView(photo, 0, at),
    segment(photo.length + segment(0).length),
    Uint8List.sublistView(photo, at),
    for (final (_, jpeg) in others) jpeg,
  ]);
}

/// What a viewer makes of [jpeg]: its size as stored, and how it is to be
/// turned if it says so. For example `6000x4000 turned 6`.
String describe(Uint8List? jpeg) {
  if (jpeg == null) return 'nothing';
  final data = ByteData.sublistView(jpeg);
  if (jpeg.length < 4 || data.getUint16(0) != 0xFFD8) return 'not a JPEG';
  if (data.getUint16(jpeg.length - 2) != 0xFFD9) return 'cut off';
  var turned = '';
  for (var at = 2; at < jpeg.length;) {
    final marker = jpeg[at + 1];
    if (marker == 0xE1 && turned.isEmpty) {
      final tiff = ByteData.sublistView(jpeg, at + 10);
      final endian = tiff.getUint8(0) == 0x49 ? Endian.little : Endian.big;
      final directory = tiff.getUint32(4, endian);
      for (var i = 0; i < tiff.getUint16(directory, endian); i++) {
        final field = directory + 2 + i * 12;
        if (tiff.getUint16(field, endian) == 0x0112) {
          turned = ' turned ${tiff.getUint16(field + 8, endian)}';
        }
      }
    }
    if (marker >= 0xC0 && marker <= 0xC3) {
      final size = '${data.getUint16(at + 7)}x${data.getUint16(at + 5)}';
      return '$size${marker == 0xC3 ? ' sensor data' : ''}$turned';
    }
    at += 2 + data.getUint16(at + 2);
  }
  return 'no picture';
}

// ---------------------------------------------------------------------------
// TIFF
// ---------------------------------------------------------------------------

/// One directory. Each field is a [Value], a [Blob], or a list of directories.
class Ifd {
  const Ifd(this.fields, {this.next});
  final Map<int, Object> fields;
  final Ifd? next;
}

/// What a field holds. [write] is told the offset the bytes end up at.
class Value {
  const Value(this.type, this.count, this.write);
  final int type;
  final int count;
  final List<int> Function(Endian endian, int offset) write;
}

/// Data that the field only gives the offset of, as for a picture.
class Blob {
  const Blob(this.content);
  final Uint8List content;
}

Value short(int value) => Value(3, 1, (endian, _) => u16(value, endian));
Value long(int value) => Value(4, 1, (endian, _) => u32(value, endian));
Value text(String value) =>
    Value(2, value.length + 1, (_, _) => [...value.codeUnits, 0]);
Value fraction(int numerator, int denominator) => Value(5, 1,
    (endian, _) => [...u32(numerator, endian), ...u32(denominator, endian)]);
Value signedFraction(int numerator, int denominator) =>
    Value(10, 1, fraction(numerator, denominator).write);
Value data(List<int> value) => Value(7, value.length, (_, _) => value);

/// Bytes that depend on the offset they end up at.
Value placed(List<int> Function(int offset) write) =>
    Value(7, write(0).length, (_, offset) => write(offset));

/// A TIFF file with [main] as its main directory.
Uint8List tiff(Ifd main, {Endian endian = Endian.little, int magic = 42}) =>
    joined([
      (endian == Endian.little ? 'II' : 'MM').codeUnits,
      u16(magic, endian),
      u32(8, endian),
      directories(main, at: 8, endian: endian),
    ]);

/// The bytes of [main] and of everything it points at, to be put [at] bytes
/// after the place that offsets count from.
Uint8List directories(Ifd main, {required int at, required Endian endian}) {
  final out = <int>[];
  final blobs = <int, Uint8List>{};
  int end() => at + out.length;

  void add(Ifd ifd) {
    final fields = ifd.fields.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    var entry = out.length + 2;
    out
      ..addAll(u16(fields.length, endian))
      ..addAll(Uint8List(fields.length * 12 + 4));
    for (final MapEntry(key: tag, value: field) in fields) {
      final value = entry + 8;
      final (type, count) = switch (field) {
        Value(:final type, :final count) => (type, count),
        List(:final length) => (4, length),
        _ => (4, 1),
      };
      out.setAll(entry, [
        ...u16(tag, endian),
        ...u16(type, endian),
        ...u32(count, endian),
      ]);
      switch (field) {
        case Blob(:final content):
          blobs[value] = content;
        case Value(:final write):
          final content = write(endian, end());
          if (content.length <= 4) {
            out.setAll(value, content);
          } else {
            out
              ..setAll(value, u32(end(), endian))
              ..addAll(content);
          }
        case List<Ifd>():
          var pointer = value;
          if (field.length > 1) {
            out.setAll(value, u32(end(), endian));
            pointer = out.length;
            out.addAll(Uint8List(field.length * 4));
          }
          for (final child in field) {
            out.setAll(pointer, u32(end(), endian));
            pointer += 4;
            add(child);
          }
      }
      entry += 12;
    }
    if (ifd.next case final next?) {
      out.setAll(entry, u32(end(), endian));
      add(next);
    }
  }

  add(main);
  blobs.forEach((pointer, content) {
    out
      ..setAll(pointer, u32(end(), endian))
      ..addAll(content);
  });
  return Uint8List.fromList(out);
}

/// Exposure details: 1/250 s, f/2.8, ISO 400, 50 mm, a third of a stop under,
/// taken at 9:05:07 on 12 September 2026.
Ifd exposure([Map<int, Object> more = const {}]) => Ifd({
      0x829A: fraction(1, 250),
      0x829D: fraction(28, 10),
      0x8827: short(400),
      0x9003: text('2026:09:12 09:05:07'),
      0x9204: signedFraction(-1, 3),
      0x920A: fraction(500, 10),
      0xA434: text('Test 50mm F1.8'),
      ...more,
    });

/// The EXIF block that a camera puts in its JPEGs.
Uint8List exifBlock({
  String model = 'Test camera',
  int? orientation,
  Endian endian = Endian.little,
  Map<int, Object> more = const {},
}) =>
    tiff(
      Ifd({
        0x0110: text(model),
        if (orientation != null) 0x0112: short(orientation),
        0x8769: [exposure(more)],
      }),
      endian: endian,
    );

// ---------------------------------------------------------------------------
// RAW formats
// ---------------------------------------------------------------------------

/// Makes one kind of RAW file from a camera that was held as [orientation]
/// says, with [sensor] bytes of sensor data: more than any preview has.
typedef RawFile = Uint8List Function({int orientation, int sensor});

/// Every format by extension, with the camera that wrote it.
const rawFiles = <String, (RawFile, String)>{
  'arw': (arw, 'ILCE-7M4'),
  'cr2': (cr2, 'Canon EOS 5D Mark III'),
  'cr3': (cr3, 'Canon EOS R6'),
  'dng': (dng, 'LEICA Q2'),
  'nef': (nef, 'NIKON D750'),
  'orf': (orf, 'E-M1MarkIII'),
  'pef': (pef, 'PENTAX K-1'),
  'raf': (raf, 'X-T4'),
  'rw2': (rw2, 'DC-S5'),
  'srw': (srw, 'NX500'),
};

Uint8List filler(int size) => Uint8List(size)..fillRange(0, size, 0x5A);

/// Sensor data the way CR2 and DNG hold it, as a lossless JPEG.
Uint8List losslessJpeg(int size) =>
    jpeg((3000, 2000), kind: 0xC3, bits: 14, data: size);

Map<int, Object> _camera(
  String model,
  int orientation, [
  Map<int, Object> details = const {},
]) =>
    {
      0x0110: text(model),
      0x0112: short(orientation),
      0x8769: [exposure(details)],
    };

/// A JPEG in fields of its own.
Map<int, Object> _linked(Uint8List jpeg) =>
    {0x0103: short(6), 0x0201: Blob(jpeg), 0x0202: long(jpeg.length)};

/// Image data in one piece.
Map<int, Object> _strip(Uint8List data, {required int compression}) => {
      0x0103: short(compression),
      0x0111: Blob(data),
      0x0117: long(data.length),
    };

Uint8List arw({int orientation = 1, int sensor = 8000}) => tiff(
      Ifd(
        {
          ..._camera('ILCE-7M4', orientation),
          ..._linked(jpeg(medium)),
          0x014A: [Ifd(_strip(filler(sensor), compression: 32767))],
        },
        next: Ifd(
          {..._linked(jpeg(thumb)), 0x0112: short(orientation)},
          next: Ifd({..._linked(jpeg(full)), 0x0112: short(orientation)}),
        ),
      ),
    );

Uint8List cr2({int orientation = 1, int sensor = 8000}) => tiff(
      Ifd(
        {
          ..._camera('Canon EOS 5D Mark III', orientation),
          ..._strip(jpeg(full), compression: 6),
        },
        next: Ifd(
          _linked(jpeg(thumb)),
          next: Ifd(
            _strip(filler(300), compression: 1),
            next: Ifd(_strip(losslessJpeg(sensor), compression: 6)),
          ),
        ),
      ),
    );

/// Adobe's format: two previews beside the sensor data, and a small one.
Uint8List dng({int orientation = 1, int sensor = 8000}) => tiff(
      Ifd({
        ..._camera('LEICA Q2', orientation),
        ..._strip(jpeg((256, 171)), compression: 7),
        0x0106: short(6),
        0xC612: data([1, 4, 0, 0]),
        0x014A: [
          Ifd({
            ..._strip(losslessJpeg(sensor), compression: 7),
            0x0106: short(32803),
          }),
          Ifd({..._strip(jpeg(medium), compression: 7), 0x0106: short(6)}),
          Ifd({..._strip(jpeg(full), compression: 7), 0x0106: short(6)}),
        ],
      }),
    );

/// A DNG by an older Leica: next to a tiny picture in the usual place, the only
/// preview is a field of the maker note, whose offsets count from the start of
/// the file.
Uint8List olderLeicaDng({int orientation = 1, int sensor = 8000}) {
  final note = placed(
    (offset) => joined([
      [...'LEICA\x00'.codeUnits, 2, 0xFF],
      directories(
        Ifd({0x0300: data(jpeg((1472, 976))), 0x0303: text('Test 1:2/50')}),
        at: offset + 8,
        endian: Endian.big,
      ),
    ]),
  );
  return tiff(
    Ifd({
      ..._camera('LEICA M (Typ 240)', orientation, {0x927C: note}),
      ..._strip(jpeg(thumb), compression: 7),
      0x0106: short(6),
      0xC612: data([1, 4, 0, 0]),
      0x014A: [
        Ifd({
          ..._strip(losslessJpeg(sensor), compression: 7),
          0x0106: short(32803),
        }),
      ],
    }),
    endian: Endian.big,
  );
}

Uint8List nef({int orientation = 1, int sensor = 8000}) => tiff(
      Ifd({
        ..._camera('NIKON D750', orientation),
        ..._strip(filler(300), compression: 1),
        0x014A: [
          Ifd(_linked(jpeg(full))),
          Ifd(_strip(filler(sensor), compression: 34713)),
          Ifd(_linked(jpeg((570, 380)))),
        ],
      }),
      endian: Endian.big,
    );

/// An older Nikon, whose small preview is only in the maker note. That is a
/// TIFF file of its own behind ten bytes.
Uint8List olderNef({int orientation = 1, int sensor = 8000}) {
  final small = jpeg((570, 380));
  final note = joined([
    [...'Nikon\x00'.codeUnits, 2, 16, 0, 0],
    tiff(
      Ifd({
        0x0011: [
          Ifd({0x0201: Blob(small), 0x0202: long(small.length)}),
        ],
      }),
      endian: Endian.big,
    ),
  ]);
  return tiff(
    Ifd({
      ..._camera('NIKON D70', orientation, {0x927C: data(note)}),
      0x014A: [
        Ifd(_linked(jpeg(full))),
        Ifd(_strip(filler(sensor), compression: 34713)),
      ],
    }),
  );
}

/// Olympus and OM System name their only preview in a directory inside the
/// maker note. Offsets count from the start of that note.
Uint8List orf({
  int orientation = 1,
  int sensor = 8000,
  String start = 'OLYMPUS\x00II\x03\x00',
}) =>
    _orf(
      orientation,
      sensor,
      (_) => joined([
        start.codeUnits,
        directories(
          Ifd({
            0x2020: [_olympusSettings],
          }),
          at: start.length,
          endian: Endian.little,
        ),
      ]),
    );

/// An older Olympus: the directory sits right in its field, and offsets count
/// from the start of the file.
Uint8List olderOrf({int orientation = 1, int sensor = 8000}) => _orf(
      orientation,
      sensor,
      (offset) => joined([
        'OLYMP\x00\x01\x00'.codeUnits,
        directories(
          Ifd({
            0x2020: placed((offset) =>
                directories(_olympusSettings, at: offset, endian: Endian.little)),
          }),
          at: offset + 8,
          endian: Endian.little,
        ),
      ]),
    );

final _olympusSettings = Ifd({
  0x0101: Blob(jpeg((3200, 2400))),
  0x0102: long(jpeg((3200, 2400)).length),
});

Uint8List _orf(int orientation, int sensor, List<int> Function(int) note) =>
    tiff(
      Ifd(
        {
          ..._camera('E-M1MarkIII', orientation, {0x927C: placed(note)}),
          ..._strip(filler(sensor), compression: 1),
        },
        next: Ifd(_linked(jpeg(thumb))),
      ),
      magic: 0x4F52,
    );

/// Pentax: the full size in the third directory, and a small one that the maker
/// note gives the place of, counted from the start of the file.
Uint8List pef({
  int orientation = 1,
  int sensor = 8000,
  String start = 'AOC\x00MM',
}) {
  final small = jpeg((640, 480));
  final note = placed(
    (offset) => joined([
      start.codeUnits,
      directories(
        Ifd({0x0003: long(small.length), 0x0004: Blob(small)}),
        at: offset + start.length,
        endian: Endian.big,
      ),
    ]),
  );
  return tiff(
    Ifd(
      {
        ..._camera('PENTAX K-1', orientation, {0x927C: note}),
        ..._strip(filler(sensor), compression: 65535),
      },
      next: Ifd(_linked(jpeg(thumb)), next: Ifd(_linked(jpeg(full)))),
    ),
    endian: Endian.big,
  );
}

Uint8List srw({int orientation = 1, int sensor = 8000}) => tiff(
      Ifd(
        {
          ..._camera('NX500', orientation),
          0x014A: [
            Ifd(_linked(jpeg(full))),
            Ifd(_strip(filler(sensor), compression: 32773)),
          ],
        },
        next: Ifd({
          0x014A: [Ifd(_linked(jpeg(thumb)))],
        }),
      ),
    );

/// Panasonic: a camera JPEG with details of its own in a field of the main
/// directory, and on newer cameras a second one in [full] size.
Uint8List rw2({int orientation = 1, int sensor = 8000, bool large = false}) =>
    tiff(
      Ifd({
        ..._camera('DC-S5', orientation),
        0x002E: data(jpeg(
          (1920, 1280),
          exif: exifBlock(model: 'DC-S5', orientation: orientation),
        )),
        if (large) 0x0127: data(jpeg(full)),
        0x0118: Blob(filler(sensor)),
      }),
      magic: 0x55,
    );

/// Fujifilm: a header that names one camera JPEG, which has all the details.
Uint8List raf({int orientation = 1, int sensor = 8000}) {
  final preview = jpeg(
    full,
    exif: exifBlock(model: 'X-T4', orientation: orientation),
  );
  return joined([
    'FUJIFILMCCD-RAW 0201'.codeUnits,
    Uint8List(64),
    u32(160),
    u32(preview.length),
    Uint8List(68),
    preview,
    filler(sensor),
  ]);
}

/// Canon CR3. Cameras write the place and size of the picture data in eight
/// bytes; [wide] false uses four, which the format allows as well.
Uint8List cr3({int orientation = 1, int sensor = 8000, bool wide = true}) {
  final largest = jpeg(full);
  final second = jpeg((1620, 1080));
  final smallest = jpeg(thumb);

  Uint8List track(int size, int offset) {
    final table = box('stbl', [
      box('stsd', [Uint8List(120)]),
      box('stsz', [Uint8List(4), u32(size), u32(1)]),
      wide
          ? box('co64', [Uint8List(4), u32(1), Uint8List(4), u32(offset)])
          : box('stco', [Uint8List(4), u32(1), u32(offset)]),
    ]);
    return box('trak', [
      box('tkhd', [Uint8List(84)]),
      box('mdia', [
        box('mdhd', [Uint8List(24)]),
        box('minf', [table]),
      ]),
    ]);
  }

  Uint8List head(int data) => joined([
        box('ftyp', ['crx \x00\x00\x00\x01crx isom'.codeUnits]),
        box('moov', [
          box('uuid', [
            hex('85c0b687820f11e08111f4ce462b6a48'),
            box('CNCV', [Uint8List(30)]),
            box('CMT1', [
              tiff(Ifd({
                0x0110: text('Canon EOS R6'),
                0x0112: short(orientation),
              })),
            ]),
            box('CMT2', [tiff(exposure())]),
            box('THMB', [
              [...u32(0), ...u16(160), ...u16(120)],
              [...u32(smallest.length), 0, 1, 0, 0],
              smallest,
            ]),
          ]),
          box('mvhd', [Uint8List(100)]),
          track(largest.length, data),
          track(sensor, data + largest.length),
        ]),
        box('uuid', [
          hex('be7acfcb97a942e89c71999491e3afac'),
          '<x:xmpmeta/>'.codeUnits,
        ]),
        box('uuid', [
          hex('eaf42b5e1c984b88b9fbb7dc406e4d16'),
          Uint8List(8),
          box('PRVW', [
            [...u32(0), ...u16(1), ...u16(1620), ...u16(1080), ...u16(1)],
            u32(second.length),
            second,
          ]),
        ]),
        if (wide) ...[
          [...u32(1), ...'mdat'.codeUnits, ...Uint8List(4)],
          u32(16 + largest.length + sensor),
        ] else
          [...u32(8 + largest.length + sensor), ...'mdat'.codeUnits],
      ]);

  return joined([head(head(0).length), largest, filler(sensor)]);
}

Uint8List box(String type, List<List<int>> content) {
  final body = joined(content);
  return joined([u32(8 + body.length), type.codeUnits, body]);
}

// ---------------------------------------------------------------------------
// Bytes
// ---------------------------------------------------------------------------

Uint8List joined(Iterable<List<int>> parts) {
  final builder = BytesBuilder();
  parts.forEach(builder.add);
  return builder.takeBytes();
}

Uint8List hex(String digits) => Uint8List.fromList([
      for (var i = 0; i < digits.length; i += 2)
        int.parse(digits.substring(i, i + 2), radix: 16),
    ]);

Uint8List u16(int value, [Endian endian = Endian.big]) =>
    Uint8List.sublistView(ByteData(2)..setUint16(0, value, endian));

Uint8List u32(int value, [Endian endian = Endian.big]) =>
    Uint8List.sublistView(ByteData(4)..setUint32(0, value, endian));

/// A file that keeps count of how much is read from it.
class CountingFile implements RandomAccessFile {
  CountingFile(this._bytes);

  final Uint8List _bytes;
  int _position = 0;
  int reads = 0;
  int bytesRead = 0;

  @override
  int lengthSync() => _bytes.length;

  @override
  void setPositionSync(int position) => _position = position;

  @override
  Uint8List readSync(int count) {
    final end = min(_position + count, _bytes.length);
    final read = _bytes.sublist(_position, end);
    _position = end;
    reads++;
    bytesRead += read.length;
    return read;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
