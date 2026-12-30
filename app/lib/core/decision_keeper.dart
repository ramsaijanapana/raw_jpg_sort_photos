import 'dart:io';

import 'package:path/path.dart' as p;

import 'cull_session.dart';
import 'file_transfer.dart';
import 'models.dart';
import 'scanner.dart';

/// Keeps every decision with its photo while photos are moved, or join others.
///
/// Decisions are stored by [PhotoPair.id]. Where photos share a name, the id
/// depends on where a photo is and on which others are there, so it can change
/// although the photo is still the same. The other way round, a new photo can
/// get the id of one that was deleted, whose decision is still in the file.
class DecisionKeeper {
  DecisionKeeper._(this._folders);

  /// Remembers which photos are in [folder] before anything happens to them.
  ///
  /// The same photos can also be in one of [others], such as its RAW/, which
  /// people review by themselves. Those are left alone unless somebody did.
  static Future<DecisionKeeper> of(
    Directory folder, {
    Iterable<Directory> others = const [],
  }) async {
    final reviewed = [
      folder,
      for (final other in others)
        if (await _sessionIn(other).exists()) other,
    ];
    return DecisionKeeper._([
      for (final folder in reviewed) ?await _Folder.of(folder),
    ]);
  }

  final List<_Folder> _folders;

  static File _sessionIn(Directory folder) =>
      File(p.join(folder.path, cullSessionFileName));

  /// Stores the decisions under the ids that the photos have now that some
  /// were [moved] or [copied].
  ///
  /// A photo that is new in a folder has the decision that was made on it where
  /// it comes from, or none. One that was there before gets that decision only
  /// if it has none. Copies have the decisions in [source], if that is given.
  /// It is only read.
  ///
  /// Returns what the person has to know about it, if anything.
  Future<List<FileFailure>> follow({
    Iterable<FileMove> moved = const [],
    Iterable<FileMove> copied = const [],
    Directory? source,
  }) async {
    final problems = <FileFailure>[];
    Future<void> attempt(
      Directory folder,
      Future<String?> Function() work,
    ) async {
      final file = _sessionIn(folder);
      String? problem;
      try {
        problem = await work();
      } on FileSystemException catch (e) {
        // When the whole folder is gone, there is more to say than this.
        if (!await isReachable(folder)) return;
        problem = await explainFailure(file, e);
      }
      if (problem != null) {
        problems.add(FileFailure(path: file.path, reason: problem));
      }
    }

    // What was decided on the files that have come, in the folders they are from.
    final origins = <_Folder>[];
    if (source != null) {
      await attempt(source, () async {
        final session = await CullSession.peek(source);
        if (session == null) return null;
        origins.add(_Folder(source, await scanPhotos(source), session.flags));
        return session.loadIssue;
      });
    }
    // Between the main folder and a RAW/ with decisions of its own.
    if (moved.isNotEmpty && _folders.length > 1) {
      for (final _Folder(:directory, :photos) in _folders) {
        await attempt(directory, () async {
          final session = await CullSession.peek(directory);
          if (session == null) return null;
          origins.add(_Folder(directory, photos, session.flags));
          return null;
        });
      }
    }

    final places = {for (final move in moved) move.from: move.to};
    final copies = {for (final copy in copied) copy.from: copy.to};
    for (final folder in _folders) {
      await attempt(
        folder.directory,
        () => folder.follow(places, copies, origins),
      );
    }
    return problems;
  }
}

/// A folder with its photos, and what was decided on them.
class _Folder {
  _Folder(this.directory, this.photos, this.decisions);

  /// Null when its photos can't be found. Then nobody can have decided on them.
  static Future<_Folder?> of(Directory directory) async {
    final List<PhotoPair> photos;
    try {
      photos = await scanPhotos(directory);
    } on FileSystemException {
      return null;
    }
    CullSession? session;
    try {
      session = await CullSession.peek(directory);
    } on FileSystemException {
      // Nor can it be read in the end, which will be told then.
    }
    return _Folder(directory, photos, session?.flags ?? const {});
  }

  final Directory directory;
  final List<PhotoPair> photos;
  final Map<String, CullFlag> decisions;

  /// Brings the file up to date, after what is here at the time was followed by
  /// moves to new [places] and by [copies], both by the old place. Decisions in
  /// the folders that are their [origins] come along.
  Future<String?> follow(
    Map<String, String> places,
    Map<String, String> copies,
    List<_Folder> origins,
  ) {
    List<PhotoPair>? now;
    return CullSession.change(directory, (there) async {
      final isNothingDecided =
          there.isEmpty && origins.every((from) => from.decisions.isEmpty);
      if (isNothingDecided) return there;
      return _changed(
        there,
        now ??= await scanPhotos(directory),
        places,
        copies,
        origins,
      );
    });
  }

  Map<String, CullFlag> _changed(
    Map<String, CullFlag> there,
    List<PhotoPair> now,
    Map<String, String> places,
    Map<String, String> copies,
    List<_Folder> origins,
  ) {
    final before = recognizePhotos(
      now,
      before: photos,
      placeOf: (path) => places[path] ?? path,
    );
    final along = <PhotoPair, CullFlag>{};
    for (final from in origins.where((it) => it.photos != photos)) {
      recognizePhotos(
        now,
        before: from.photos,
        placeOf: (path) => places[path] ?? copies[path],
      ).forEach((photo, same) {
        final flag = from.decisions[same.id];
        if (flag != null) along.putIfAbsent(photo, () => flag);
      });
    }

    final arrived = {...places.values, ...copies.values};
    final idsBefore = {for (final photo in photos) photo.id};
    final result = Map.of(there);
    for (final MapEntry(key: photo, value: same) in before.entries) {
      if (same.id != photo.id) result.remove(same.id);
    }
    for (final photo in now) {
      final id = photo.id;
      final same = before[photo];
      // Photos can be decided on while others are still coming in. Under an id
      // that is new, only somebody who has seen the photo there can do that.
      final isDecidedOnHere =
          !idsBefore.contains(id) && there[id] != decisions[id];
      if (!isDecidedOnHere) {
        if (there[same?.id] case final flag?) {
          result[id] = flag;
        } else if (same != null || _isAmong(arrived, photo)) {
          result.remove(id);
        }
      }
      if (along[photo] case final flag?) result.putIfAbsent(id, () => flag);
    }
    return result;
  }

  static bool _isAmong(Set<String> files, PhotoPair photo) =>
      files.contains(photo.raw?.path) || files.contains(photo.jpg?.path);
}
