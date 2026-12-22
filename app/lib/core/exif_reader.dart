import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'raw_preview/byte_source.dart';
import 'raw_preview/jpeg_scan.dart';
import 'raw_preview/raw_layout.dart';
import 'raw_preview/tiff_ifd.dart';

/// Compact summary of EXIF metadata extracted from a photo.
class ExifSummary {
  const ExifSummary({
    this.camera,
    this.shutter,
    this.aperture,
    this.iso,
    this.focal,
    this.lens,
    this.bias,
    this.capturedAt,
  });

  final String? camera;
  final String? shutter;
  final String? aperture;
  final String? iso;
  final String? focal;

  /// Lens model, such as `FE 85mm F1.8`.
  final String? lens;

  /// Exposure compensation, such as `+0.7 EV` or `−1 EV`. Null when it is zero.
  final String? bias;

  /// Camera clock time when the photo was taken.
  final DateTime? capturedAt;

  /// Human-readable single line joining non-null parts with ' · '.
  String get line {
    final parts = <String>[
      ?camera,
      ?shutter,
      ?aperture,
      ?iso,
      ?focal,
    ];
    return parts.join(' · ');
  }

  bool get isEmpty =>
      camera == null &&
      shutter == null &&
      aperture == null &&
      iso == null &&
      focal == null &&
      lens == null &&
      bias == null &&
      capturedAt == null;
}

/// Reads the exposure details of the RAW or JPG [file] in a background
/// isolate, touching only the part of the file that holds them.
///
/// Returns null when there are none or the file cannot be read. Never throws.
Future<ExifSummary?> readExif(File file) {
  final path = file.path;
  return Isolate.run(() {
    try {
      final file = File(path).openSync();
      try {
        return _summarize(FileSource(file));
      } finally {
        file.closeSync();
      }
    } on FileSystemException {
      return null;
    }
  });
}

/// Reads the exposure details from the [bytes] of a RAW or JPG file.
///
/// Returns null when there are none. Never throws.
ExifSummary? readExifSummary(Uint8List bytes) =>
    _summarize(MemorySource(bytes));

ExifSummary? _summarize(ByteSource source) {
  final jpeg = JpegHeader.read(source, (offset: 0, length: source.length));
  final directories =
      jpeg == null ? RawLayout.read(source)?.exif : jpeg.exif?.exif;
  if (directories == null) return null;

  T? first<T>(T? Function(TiffDirectory directory) read) {
    for (final directory in directories) {
      if (read(directory) case final value?) return value;
    }
    return null;
  }

  final summary = ExifSummary(
    camera: first((directory) => directory.text(0x0110)),
    shutter: first((directory) => _shutter(directory.fraction(0x829A))),
    aperture: first((directory) => _aperture(directory.fraction(0x829D))),
    iso: first(_iso),
    focal: first((directory) => _focal(directory.fraction(0x920A))),
    lens: first((directory) => _lens(directory.text(0xA434))),
    bias: first((directory) => _bias(directory.fraction(0x9204))),
    // When the photo was taken, or else when it was digitized. In a camera
    // that is the same moment.
    capturedAt: first((directory) => _date(directory.text(0x9003))) ??
        first((directory) => _date(directory.text(0x9004))),
  );
  return summary.isEmpty ? null : summary;
}

/// [fraction] as a number, or null when it is missing or not between [least]
/// and [most].
///
/// Cameras write zero for what they do not know, such as the aperture of a lens
/// without electronics, and a damaged file can say anything.
double? _within(double least, double most, (int, int)? fraction) {
  if (fraction == null) return null;
  final value = fraction.$1 / fraction.$2;
  return value >= least && value <= most ? value : null;
}

String? _shutter((int, int)? seconds) {
  // From a millionth of a second to a day.
  final value = _within(1e-6, 86400, seconds);
  if (value == null) return null;
  final (num, den) = seconds!;
  // Below a second people think in 1/x. That only suits fractions that come
  // out even or nearly so: 2/3 of a second is not "1/1s" or "1/2s".
  return value >= 1 || (value >= 0.25 && den % num != 0)
      ? '${_decimal(value)}s'
      : '1/${(den / num).round()}s';
}

String? _aperture((int, int)? number) {
  final value = _within(0.5, 1000, number);
  if (value == null) return null;
  // The few lenses beyond f/1 go by their second decimal: f/0.95 is not f/0.9.
  return 'f/${_decimal(value, digits: value < 1 ? 2 : 1)}';
}

String? _focal((int, int)? millimeters) {
  final value = _within(0.5, 50000, millimeters);
  return value == null ? null : '${value.round()}mm';
}

String? _iso(TiffDirectory directory) {
  // The original field ends at 65535, which cameras use for "too large, see
  // the fields that were added later".
  const fields = [0x8827, 0x8831, 0x8832, 0x8833];
  for (final field in fields) {
    final value = directory.integer(field) ?? 0;
    if (value > 0 && value != 65535 && value < 10000000) return 'ISO $value';
  }
  return null;
}

/// Without a lens they know, some cameras write a row of dashes.
String? _lens(String? name) =>
    name != null && name.contains(RegExp('[A-Za-z0-9]')) ? name : null;

String? _bias((int, int)? stops) {
  if (stops == null) return null;
  // Some cameras (Leica M8) mark it as a number that is never negative. A
  // little less than zero then looks like four billion.
  final signed = (stops.$1.toSigned(32), stops.$2.toSigned(32));
  final value = _within(-20, 20, signed);
  if (value == null) return null;
  final shown = _decimal(value.abs());
  return shown == '0' ? null : '${value < 0 ? '−' : '+'}$shown EV';
}

DateTime? _date(String? text) {
  final match = RegExp(r'^(\d{4})\D(\d\d)\D(\d\d)\D(\d\d)\D(\d\d)\D(\d\d)')
      .firstMatch(text ?? '');
  if (match == null) return null;
  int part(int group) => int.parse(match[group]!);
  final date =
      DateTime(part(1), part(2), part(3), part(4), part(5), part(6));
  // A clock that was never set gives month and day zero, which DateTime would
  // turn into the end of November.
  return date.month == part(2) && date.day == part(3) ? date : null;
}

/// [value] with up to so many [digits] after the point, but no zeros at the end.
String _decimal(double value, {int digits = 1}) =>
    value.toStringAsFixed(digits).replaceFirst(RegExp(r'\.?0+$'), '');
