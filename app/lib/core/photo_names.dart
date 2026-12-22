import 'package:path/path.dart' as p;

import 'constants.dart';

/// Whether the name of the file at [path] is that of a photo.
bool isPhoto(String path) =>
    (isRaw(path) || isJpg(path)) && !isAppleDouble(path);

/// The name that all files of a photo share: `IMG_1` for `IMG_1.ARW`,
/// `IMG_1.JPG`, `IMG_1.xmp` and `IMG_1.ARW.xmp`.
String stemOf(String path) {
  final name = p.basenameWithoutExtension(path);
  return isSidecar(path) && (isRaw(name) || isJpg(name))
      ? p.basenameWithoutExtension(name)
      : name;
}

/// Whether [sidecar] can hold edits of the photo file [photo], going by their
/// names.
///
/// `IMG_1.xmp` fits every file of `IMG_1`, `IMG_1.ARW.xmp` only `IMG_1.ARW`.
/// Case does not matter.
bool isSidecarOf(String sidecar, String photo) {
  final subject = p.basenameWithoutExtension(sidecar).toLowerCase();
  final name = p.basename(photo).toLowerCase();
  return subject == name || subject == p.basenameWithoutExtension(name);
}

/// [name] with a number after the part that all files of its photo share:
/// `IMG_1 (2).ARW.xmp`. The number 0 stands for the name as it is.
String numberedName(String name, int number) {
  if (number == 0) return name;
  final stem = stemOf(name);
  return '$stem ($number)${name.substring(stem.length)}';
}

final _numberedStem = RegExp(r'^(.*) \((\d+)\)$');

/// Takes a [stem] with a number apart: `IMG_1 (2)` is number 2 of `IMG_1`.
/// Null when it has none.
({String stem, int number})? numberIn(String stem) {
  if (!stem.endsWith(')')) return null;
  final match = _numberedStem.firstMatch(stem);
  final number = int.tryParse(match?[2] ?? '');
  return number == null ? null : (stem: match![1]!, number: number);
}
