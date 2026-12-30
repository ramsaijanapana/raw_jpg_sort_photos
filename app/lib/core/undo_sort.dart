import 'dart:io';

import 'package:path/path.dart' as p;

import 'constants.dart';
import 'decision_keeper.dart';
import 'file_transfer.dart';
import 'models.dart';
import 'path_lock.dart';
import 'photo_names.dart';

/// Puts every file that [result] moved back where it came from, and with them
/// the XMP edits that were added to these photos since.
///
/// Never overwrites: a photo whose original place has been taken since stays
/// where it is, with all its files, and is reported in [UndoResult.failures].
/// While something else brings files into the same folders, it waits.
Future<UndoResult> undoSort(
  SortResult result, {
  void Function(SortProgress)? onProgress,
}) async {
  if (result.moves.isEmpty) return const UndoResult(restored: 0);
  final folder = Directory(p.dirname(result.moves.first.from));
  final lock = await PathLock.ofShoot(folder);
  try {
    final sorted = [
      for (final name in const ['RAW', 'JPG'])
        Directory(p.join(folder.path, name)),
    ];
    final decisions = await DecisionKeeper.of(folder, others: sorted);

    final undo = _Undo(folder);
    var current = 0, rawsDone = 0, jpgsDone = 0;
    // Two photos can have had the same place, one after the other. The one that
    // left it last gets it back.
    for (final photo in _byStem(result.moves).values.toList().reversed) {
      final doneBefore = undo.done.length;
      await undo.putBack(
        photo,
        beforeEach: (move) => onProgress?.call(
          SortProgress(
            current: ++current,
            total: result.moves.length,
            fileName: p.basename(move.from),
            rawsDone: rawsDone,
            jpgsDone: jpgsDone,
          ),
        ),
      );
      for (final move in undo.done.skip(doneBefore)) {
        if (isRaw(move.from)) rawsDone++;
        if (isJpg(move.from)) jpgsDone++;
      }
    }
    await undo.bringNewEdits();

    await Future.wait(sorted.map(_removeIfEmpty));
    return UndoResult(
      restored: undo.done.length,
      sidecarCount: undo.newEdits,
      failures: [
        for (final MapEntry(key: path, value: reason) in undo.problems.entries)
          FileFailure(path: path, reason: reason),
        ...await decisions.follow(
          moved: [
            for (final move in undo.done)
              FileMove(from: move.to, to: move.from),
          ],
        ),
      ],
    );
  } finally {
    lock?.release();
  }
}

/// The files of one photo have the same name but for the extension, also when
/// they were not sorted together.
Map<String, List<FileMove>> _byStem(List<FileMove> moves) {
  final photos = <String, List<FileMove>>{};
  for (final move in moves) {
    (photos[stemOf(move.to).toLowerCase()] ??= []).add(move);
  }
  return photos;
}

class _Undo {
  _Undo(this.folder);

  /// The folder that was sorted.
  final Directory folder;

  /// The moves that were taken back.
  final done = <FileMove>[];

  /// How many XMP files went along that the sort had not moved.
  int newEdits = 0;

  /// Why files could not be put back, by path.
  final problems = <String, String>{};

  bool _folderGone = false;

  /// Puts the files of one photo back.
  ///
  /// Not even one of them, when another file has taken the place of any. That
  /// file would pass for a part of this photo, or get its edits.
  Future<void> putBack(
    List<FileMove> photo, {
    required void Function(FileMove move) beforeEach,
  }) async {
    final back = <FileMove>[];
    final staying = <FileMove>[];
    FileMove? displaced;
    for (final move in photo) {
      if (!_folderGone) beforeEach(move);
      final leader = displaced ??
          staying.where((other) => _isBeside(move.to, other.to)).firstOrNull;
      if (leader != null) {
        _leaveWith(leader, move);
      } else if (await _move(File(move.to), move.from)) {
        back.add(move);
      } else if (problems[move.to] == nameTaken && !isSidecar(move.to)) {
        problems[move.to] = 'Another file has taken its old place';
        displaced = move;
      } else if (!_folderGone && await isTaken(move.to)) {
        staying.add(move);
      }
    }
    for (final move in back) {
      if (displaced != null && await _moveAgain(move)) {
        _leaveWith(displaced, move);
      } else {
        done.add(move);
      }
    }
  }

  /// Returns false when the file has lost its new place as well. It counts as
  /// put back then.
  static Future<bool> _moveAgain(FileMove move) async {
    try {
      await moveFile(File(move.from), move.to);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  void _leaveWith(FileMove leader, FileMove move) =>
      problems[move.to] = 'It belongs to ${p.basename(leader.to)}, which '
          'can’t be put back';

  /// Brings the XMP files that were added to the photos since the sort.
  Future<void> bringNewEdits() async {
    final photos = _byStem(done);
    for (final path in {for (final move in done) p.dirname(move.to)}) {
      final edits = <File>[];
      final staying = <String, List<String>>{};
      try {
        await for (final entity in Directory(path).list(followLinks: false)) {
          if (entity is File && isSidecar(entity.path)) {
            edits.add(entity);
          } else if (isPhoto(entity.path)) {
            (staying[stemOf(entity.path).toLowerCase()] ??= [])
                .add(entity.path);
          }
        }
      } on FileSystemException {
        continue;
      }
      for (final file in edits) {
        final stem = stemOf(file.path).toLowerCase();
        final photo = photos[stem]
            ?.where((move) => _isBeside(file.path, move.to))
            .firstOrNull;
        if (photo == null || problems.containsKey(file.path)) continue;
        // They may as well be of a photo that stays. Not of a JPG, though, when
        // there is a RAW: that is what programs edit.
        final others = (staying[stem] ?? const [])
            .where((other) => isRaw(other) || !isRaw(photo.to));
        if (others.any((other) => _isBeside(file.path, other))) continue;
        final before = photo.editsBefore[file.path];
        if (before == (await FileStat.stat(file.path)).modified) continue;
        final target = p.join(folder.path, _nameBack(file.path, photo));
        if (await _move(file, target)) newEdits++;
      }
    }
  }

  /// Returns false, and notes why, when [file] has to stay.
  Future<bool> _move(File file, String target) async {
    if (_folderGone) {
      problems[file.path] =
          'The folder is gone. Its drive may have been disconnected';
      return false;
    }
    try {
      await moveFile(file, target);
      return true;
    } on FileSystemException catch (e) {
      problems[file.path] = await explainFailure(file, e);
      _folderGone = !await isReachable(folder);
      return false;
    }
  }

  /// Whether the file at [path] holds edits of [photo] and lies next to it.
  static bool _isBeside(String path, String photo) =>
      isSidecar(path) &&
      p.dirname(path) == p.dirname(photo) &&
      isSidecarOf(path, photo);

  /// The name of the [edits] when their [photo] has its old name again, without
  /// a number that it had got.
  static String _nameBack(String edits, FileMove photo) {
    final name = p.basename(edits);
    final stem = stemOf(photo.from);
    return stem == stemOf(photo.to)
        ? name
        : '$stem${name.substring(stemOf(name).length)}';
  }
}

Future<void> _removeIfEmpty(Directory folder) async {
  try {
    // Deleting a link would remove the link, whatever is in the folder.
    final type = await FileSystemEntity.type(folder.path, followLinks: false);
    if (type == FileSystemEntityType.directory) await folder.delete();
  } on FileSystemException {
    // Not empty.
  }
}
