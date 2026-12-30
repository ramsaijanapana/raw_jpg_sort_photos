import 'dart:io';

import 'models.dart';

/// What has become of a folder since somebody had a look at it.
enum FolderFate {
  /// At least one of its photos is there as it was.
  same,

  /// Other photos are in the places of its own.
  replaced,

  /// None of its photos is in its place: they were moved, or their drive is
  /// gone.
  notFound,
}

/// Knows a folder again by a few of its photos.
///
/// Two cards from cameras of the same model often have the same name, and so
/// have their photos. What was decided on those of one card must not end up on
/// the other, just because that is in the reader now.
class KnownFolder {
  KnownFolder._(this._photos);

  /// Remembers the folder in which the [photos] are.
  static Future<KnownFolder> of(List<PhotoPair> photos) async {
    const enough = 8;
    final last = photos.length - 1;
    final some = photos.length <= enough
        ? photos
        : [for (var i = 0; i < enough; i++) photos[last * i ~/ (enough - 1)]];
    final paths = [for (final photo in some) photo.primary.path];
    final looks = await Future.wait(paths.map(FileStat.stat));
    return KnownFolder._(
      Map.fromIterables(paths, looks)
        // One that is gone already must not seem to be another when it is back.
        ..removeWhere((_, look) => look.type == FileSystemEntityType.notFound),
    );
  }

  /// What the photos were like, by path.
  final Map<String, FileStat> _photos;

  /// Asks the drive. [placeOf] gives the path that a photo should have by now,
  /// if the app has moved it.
  Future<FolderFate> look([String Function(String path)? placeOf]) async {
    var fate = FolderFate.notFound;
    for (final MapEntry(key: path, value: before) in _photos.entries) {
      final now = await FileStat.stat(placeOf?.call(path) ?? path);
      if (now.type == FileSystemEntityType.notFound) continue;
      if (now.size == before.size && now.modified == before.modified) {
        return FolderFate.same;
      }
      fate = FolderFate.replaced;
    }
    return fate;
  }
}
