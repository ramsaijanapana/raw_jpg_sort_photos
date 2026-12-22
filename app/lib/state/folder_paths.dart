import 'dart:io';

import 'package:path/path.dart' as p;

/// Where the folder at [path] really is, whichever way leads there: through a
/// link, with a slash at the end, or in other case on a drive that ignores it.
///
/// Also tells where a folder would be that is gone. Asks the drive without
/// holding up the screen, because a network drive can take long to answer.
Future<String> realPath(String path) async {
  try {
    return await Directory(path).resolveSymbolicLinks();
  } on FileSystemException {
    final parent = p.dirname(path);
    if (parent == path) return path;
    return p.join(await realPath(parent), p.basename(path));
  }
}

/// The real places of the photos that Review shows of the folder [open], which
/// can be in its subfolders RAW and JPG as well.
Future<Set<String>> photoFoldersOf(String open) async => {
      await realPath(open),
      for (final name in const ['RAW', 'JPG'])
        await realPath(p.join(open, name)),
    };

/// Whether a sort of the folder [sorted], or one that brings photos there, can
/// touch photos that Review shows of the folder [open].
Future<bool> sharePhotos(String open, String sorted) async {
  // A sort goes about the same places.
  final folders = await photoFoldersOf(open);
  return folders.intersection(await photoFoldersOf(sorted)).isNotEmpty;
}
