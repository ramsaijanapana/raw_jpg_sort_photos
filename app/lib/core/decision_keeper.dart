import 'dart:io';

import 'package:path/path.dart' as p;

import 'cull_session.dart';
import 'file_transfer.dart';
import 'models.dart';
import 'scanner.dart';

/// Keeps every decision with its photo while photos in a folder are moved, or
/// others join them.
///
/// Decisions are stored by [PhotoPair.id]. Where photos share a name, the id
/// depends on where a photo is and on which others are there, so it can change
/// although the photo is still the same.
class DecisionKeeper {
  DecisionKeeper._(this._folder, this._ids);

  /// Remembers which photos are in [folder], before anything happens to them.
  static Future<DecisionKeeper> of(Directory folder) async {
    try {
      return DecisionKeeper._(folder, await _idsIn(folder));
    } on FileSystemException {
      // Photos that cannot be found cannot have been decided on either.
      return DecisionKeeper._(folder, const {});
    }
  }

  final Directory _folder;

  /// The id of every photo, by the path of its main file.
  final Map<String, String> _ids;

  static Future<Map<String, String>> _idsIn(Directory folder) async => {
        for (final photo in await scanPhotos(folder))
          photo.primary.path: photo.id,
      };

  /// Stores the decisions under the ids that the photos have after [moves].
  ///
  /// Returns what the person has to know about it, if anything.
  Future<List<FileFailure>> follow(Iterable<FileMove> moves) async {
    String? problem;
    try {
      problem = await CullSession.changeIds(_folder, () async {
        final ids = await _idsIn(_folder);
        final paths = {for (final move in moves) move.from: move.to};
        return {
          for (final MapEntry(key: path, value: id) in _ids.entries)
            if (ids[paths[path] ?? path] case final newId? when newId != id)
              id: newId,
        };
      });
    } on FileSystemException catch (e) {
      problem = await explainFailure(_session, e);
    }
    return [
      if (problem != null) FileFailure(path: _session.path, reason: problem),
    ];
  }

  File get _session => File(p.join(_folder.path, cullSessionFileName));
}
