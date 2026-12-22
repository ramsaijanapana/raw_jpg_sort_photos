import 'dart:io';
import 'package:path/path.dart' as p;
import 'constants.dart';
import 'models.dart';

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
  Future<List<File>> filesIn(Directory dir) async {
    if (!await dir.exists()) return const [];
    return [
      await for (final entity in dir.list())
        if (entity is File && !isAppleDouble(entity.path)) entity,
    ];
  }

  final root = await filesIn(folder);
  final rawDir = await filesIn(Directory(p.join(folder.path, 'RAW')));
  final jpgDir = await filesIn(Directory(p.join(folder.path, 'JPG')));

  final jpgs = <String, File>{
    for (final f in jpgDir.where((f) => isJpg(f.path)))
      p.basenameWithoutExtension(f.path): f,
    for (final f in root.where((f) => isJpg(f.path)))
      p.basenameWithoutExtension(f.path): f,
  };
  final photos = <PhotoPair>[];
  final paired = <String>{};
  for (final raw in [...rawDir, ...root].where((f) => isRaw(f.path))) {
    final stem = p.basenameWithoutExtension(raw.path);
    paired.add(stem);
    photos.add(PhotoPair(stem: stem, raw: raw, jpg: jpgs[stem]));
  }
  for (final MapEntry(key: stem, value: jpg) in jpgs.entries) {
    if (!paired.contains(stem)) photos.add(PhotoPair(stem: stem, jpg: jpg));
  }
  photos.sort((a, b) => a.stem.compareTo(b.stem));
  return photos;
}
