import 'dart:io';
import 'package:path/path.dart' as p;
import 'constants.dart';
import 'models.dart';
import 'photo_names.dart';

/// Scans [folder] for RAW files.
///
/// Includes files in [folder] itself and in [folder/RAW/] if that subdirectory
/// exists. Results are sorted by file name (base name, not full path).
Future<List<File>> scanRaws(Directory folder) async {
  final photos = await scanPairs(folder);
  return [for (final photo in photos) photo.raw!];
}

/// Scans [folder] for RAW files and pairs each with its companion JPG.
///
/// JPGs that have no RAW are left out; use [scanPhotos] to include them.
Future<List<PhotoPair>> scanPairs(Directory folder) async {
  final photos = await scanPhotos(folder);
  return [
    for (final photo in photos)
      if (photo.raw != null) photo,
  ];
}

/// Finds every photo in [folder]: RAW files, JPGs, and RAW+JPG pairs matched
/// by file name.
///
/// Looks in [folder] itself and in its `RAW/` and `JPG/` subfolders, so a
/// folder reads the same before and after sorting. Sorted by stem.
///
/// Throws a [FileSystemException] when [folder] cannot be read.
Future<List<PhotoPair>> scanPhotos(Directory folder) async {
  final found = await _filesIn(folder, '');
  for (final name in const ['JPG', 'RAW']) {
    final subfolder = Directory(p.join(folder.path, name));
    if (await subfolder.exists()) {
      found.addAll(await _filesIn(subfolder, '$name/'));
    }
  }
  final byStem = <String, List<_Found>>{};
  for (final file in found) {
    (byStem[stemOf(file.name).toLowerCase()] ??= []).add(file);
  }
  final groups = [
    for (final files in byStem.values)
      if (_photosFrom(files) case final photos when photos.isNotEmpty) photos,
  ];

  // The first photo of each name goes by that name alone, the others by their
  // path. A name can look just like the path of another photo.
  final stems = {for (final photos in groups) photos.first.stem};
  String idOf(_Photo photo, int index) => index == 0
      ? photo.stem
      : stems.contains(photo.primary.path)
          ? './${photo.primary.path}'
          : photo.primary.path;

  return [
    for (final photos in groups)
      for (final (index, photo) in photos.indexed)
        PhotoPair(
          stem: photo.stem,
          id: idOf(photo, index),
          raw: photo.raw?.file,
          jpg: photo.jpg?.file,
          sidecars: [for (final sidecar in photo.sidecars) sidecar.file],
        ),
  ]..sort((a, b) {
      final byStem = a.stem.compareTo(b.stem);
      return byStem != 0 ? byStem : a.id.compareTo(b.id);
    });
}

/// A photo file or sidecar that a scan came across.
class _Found {
  _Found(this.file, this.folder) : name = p.basename(file.path);

  final File file;

  /// The subfolder it is in, such as `RAW/`, or empty for the main folder.
  final String folder;
  final String name;

  String get path => '$folder$name';
  bool get isSorted => folder.isNotEmpty;
}

class _Photo {
  _Photo(this.raw, this.jpg);

  final _Found? raw;
  final _Found? jpg;
  final sidecars = <_Found>[];

  _Found get primary => raw ?? jpg!;
  String get stem => stemOf(primary.name);

  bool hasFile(bool Function(_Found file) test) =>
      [raw, jpg].nonNulls.any(test);
}

Future<List<_Found>> _filesIn(Directory directory, String folder) async => [
      await for (final entity in directory.list())
        if (entity is File && (isPhoto(entity.path) || isSidecar(entity.path)))
          _Found(entity, folder),
    ];

/// Makes photos out of [files], which all have the same stem.
///
/// The first one keeps that name for its id. It has to stay the same photo
/// when the folder is sorted, and when photos of the same name are added
/// later: decisions are stored under it.
List<_Photo> _photosFrom(List<_Found> files) {
  files.sort(_byPrecedence);
  final raws = files.where((file) => isRaw(file.name)).toList();
  final jpgs = files.where((file) => isJpg(file.name)).toList();

  _Found? jpgFor(_Found raw) {
    bool isBeside(_Found file) => file.isSorted == raw.isSorted;
    var candidates = jpgs.where(isBeside);
    // A JPG from the other place may only be used if it cannot belong to a RAW
    // over there.
    if (candidates.isEmpty && raws.every(isBeside)) candidates = jpgs;
    final stem = stemOf(raw.name);
    return candidates.where((jpg) => stemOf(jpg.name) == stem).firstOrNull ??
        candidates.firstOrNull;
  }

  final photos = [for (final raw in raws) _Photo(raw, jpgFor(raw))];
  final paired = {for (final photo in photos) photo.jpg};
  photos
    ..addAll([
      for (final jpg in jpgs)
        if (!paired.contains(jpg)) _Photo(null, jpg),
    ])
    ..sort((a, b) => _byPrecedence(a.primary, b.primary));

  for (final sidecar in files.where((file) => isSidecar(file.name))) {
    for (final photo in _ownersOf(sidecar, photos)) {
      photo.sidecars.add(sidecar);
    }
  }
  return photos;
}

/// Sorted photos come first, then RAW files, then what is first by name.
///
/// Except that `.jpg` goes before `.jpeg`: that is what cameras write, and the
/// other is more likely to be an edited version.
int _byPrecedence(_Found a, _Found b) {
  if (a.isSorted != b.isSorted) return a.isSorted ? -1 : 1;
  if (isRaw(a.name) != isRaw(b.name)) return isRaw(a.name) ? -1 : 1;
  if (a.name.length != b.name.length) return a.name.length - b.name.length;
  final byName = a.name.compareTo(b.name);
  return byName != 0 ? byName : a.folder.compareTo(b.folder);
}

/// The photos that [sidecar] holds edits of.
///
/// More than one when two RAW files have the same name. In the main folder,
/// it can also belong to a photo that was sorted without it.
Iterable<_Photo> _ownersOf(_Found sidecar, List<_Photo> photos) {
  final fitting = photos.where(
    (photo) => photo.hasFile((file) => isSidecarOf(sidecar.name, file.name)),
  );
  var owners = fitting.where(
    (photo) => photo.hasFile((file) => file.folder == sidecar.folder),
  );
  if (owners.isEmpty && !sidecar.isSorted) owners = fitting;
  final withRaw = owners.where((photo) => photo.raw != null);
  return withRaw.isEmpty ? owners : withRaw;
}
