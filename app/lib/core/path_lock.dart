import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Keeps everything else that would write to the same places waiting, in this
/// window of the app and in all others on this computer.
///
/// Two windows that bring in photos of the same names side by side would give
/// one of them the number that the other has just chosen. And not every drive
/// can rename a file only if the name is free (see `renameIfFree`). On those, a
/// moment lies between looking and renaming, which two windows find sooner or
/// later: one photo would replace the other.
class PathLock {
  PathLock._(this._places);

  /// Waits until nobody else holds any of the [paths]. Returns null when
  /// [shouldCancel] says so first.
  static Future<PathLock?> of(
    Iterable<String> paths, {
    bool Function()? shouldCancel,
  }) async {
    final places = {
      for (final path in paths)
        _placeOf(await _realPath(p.canonicalize(path))),
    };
    while (!_takeAll(places)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (shouldCancel != null && shouldCancel()) return null;
    }
    return PathLock._(places);
  }

  /// Does the same for the folders that a sort in, or into, [folder] writes to.
  static Future<PathLock?> ofShoot(
    Directory folder, {
    bool Function()? shouldCancel,
  }) =>
      of(
        [
          folder.path,
          for (final name in const ['RAW', 'JPG']) p.join(folder.path, name),
        ],
        shouldCancel: shouldCancel,
      );

  final Set<int> _places;

  /// Lets the others go on.
  void release() => _places.forEach(_giveBack);

  /// An empty file that all windows share. Every path is a byte of it, which
  /// one of them can lock. The system unlocks it when the app ends, however
  /// that happens. Null when there is no such file: then only this window is
  /// kept in order.
  static final RandomAccessFile? _file = () {
    try {
      return File(p.join(Directory.systemTemp.path, 'photo-sorter.lock'))
          .openSync(mode: FileMode.append);
    } on FileSystemException {
      return null;
    }
  }();

  /// What is locked in this window. The system does not tell its parts apart.
  static final _taken = <int>{};

  static bool _takeAll(Set<int> places) {
    final taken = <int>[];
    for (final place in places) {
      if (!_take(place)) {
        taken.forEach(_giveBack);
        return false;
      }
      taken.add(place);
    }
    return true;
  }

  static bool _take(int place) {
    if (!_taken.add(place)) return false;
    try {
      _file?.lockSync(FileLock.exclusive, place, place + 1);
    } on FileSystemException catch (e) {
      if (_isHeld(e)) {
        _taken.remove(place);
        return false;
      }
      // This system has no such locks, which is no reason to keep anyone
      // waiting.
    }
    return true;
  }

  static void _giveBack(int place) {
    _taken.remove(place);
    try {
      _file?.unlockSync(place, place + 1);
    } on FileSystemException {
      // It was never locked.
    }
  }

  /// `ERROR_LOCK_VIOLATION` on Windows, `EACCES` and `EAGAIN` elsewhere.
  static bool _isHeld(FileSystemException error) {
    final codes = switch (Platform.operatingSystem) {
      'windows' => const {33},
      'macos' || 'ios' => const {13, 35},
      _ => const {13, 11},
    };
    return codes.contains(error.osError?.errorCode);
  }

  /// Two paths on the same byte would do no harm: one waits for the other.
  static int _placeOf(String path) => path
      .toLowerCase()
      .codeUnits
      .fold(0, (place, unit) => (place * 1000003 ^ unit) & 0xfffffffffffff);

  /// Follows the links in [path], as far as there is anything yet.
  static Future<String> _realPath(String path) async {
    try {
      return await File(path).resolveSymbolicLinks();
    } on FileSystemException {
      final parent = p.dirname(path);
      return parent == path
          ? path
          : p.join(await _realPath(parent), p.basename(path));
    }
  }
}
