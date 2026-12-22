import 'dart:io';

import 'package:path/path.dart' as p;

import 'constants.dart';
import 'file_transfer.dart';
import 'models.dart';
import 'photo_names.dart';

/// A folder that photos are brought into, and the names in use there.
///
/// Listed once, so that nobody has to ask the drive about every single file.
/// Names are compared without case, because cards and the drives of macOS and
/// Windows take `img_1.arw` and `IMG_1.ARW` for the same file.
class DestinationFolder {
  DestinationFolder._(this.path);

  /// Lists the folder at [path]. One that does not exist yet is empty, and is
  /// created when the first file arrives.
  ///
  /// Throws a [FileSystemException] when it exists but cannot be read.
  static Future<DestinationFolder> open(String path) async {
    final folder = DestinationFolder._(path);
    final directory = Directory(path);
    if (await directory.exists()) {
      folder._exists = true;
      await for (final entity in directory.list(followLinks: false)) {
        final name = p.basename(entity.path);
        folder._add(name);
        if (entity is! Directory && isPhoto(name)) folder.photosFound++;
      }
    }
    return folder;
  }

  final String path;

  /// How many photo files were in the folder when it was listed.
  int photosFound = 0;

  bool _exists = false;
  bool _onlyPlainNames = true;

  /// The names in use, by themselves and by how they read in lower case.
  final _names = <String, String>{};
  final _stems = <String>{};
  final _numbers = <String, Set<int>>{};

  static final _numberedStem = RegExp(r'^(.*) \((\d+)\)$');

  /// ASCII without the `~`, see [occupantOf].
  static final _plainName = RegExp(r'^[\x00-\x7d]*$');

  void _add(String name) {
    if (_onlyPlainNames) _onlyPlainNames = _plainName.hasMatch(name);
    final stem = stemOf(name.toLowerCase());
    _names[name.toLowerCase()] ??= name;
    _names[name] = name;
    _stems.add(stem);
    if (!stem.endsWith(')')) return;
    final match = _numberedStem.firstMatch(stem);
    final number = int.tryParse(match?[2] ?? '');
    if (number != null) (_numbers[match![1]!] ??= {}).add(number);
  }

  /// The name of whatever in the folder is in the way of [name], which can be
  /// written differently. Null when nothing is.
  Future<String?> occupantOf(String name) async {
    final occupant = _names[name] ?? _names[name.toLowerCase()];
    // A drive can take two spellings for the same name: an É written as one
    // character or as an E and its accent, or on Windows `IMG_00~1.ARW` for a
    // longer name. Which ones, only the drive itself knows.
    if (occupant != null || _onlyPlainNames && _plainName.hasMatch(name)) {
      return occupant;
    }
    final type =
        await FileSystemEntity.type(p.join(path, name), followLinks: false);
    return type == FileSystemEntityType.notFound ? null : name;
  }

  /// Whether any file of a photo called [stem] is in the folder.
  bool hasStem(String stem) => _stems.contains(stem.toLowerCase());

  /// The numbers in use behind [stem], as in `IMG_1 (2).ARW`.
  Set<int> numbersOf(String stem) => _numbers[stem.toLowerCase()] ?? const {};

  Future<void> _create() async {
    if (_exists) return;
    try {
      // Only this one folder. If the folder around it has gone together with
      // its drive, creating that would put the photos on the wrong drive.
      await Directory(path).create();
      _exists = true;
    } on FileSystemException {
      if (await FileSystemEntity.isFile(path)) {
        throw FileSystemException(
          'A file named ${p.basename(path)} is where the folder should be',
          path,
        );
      }
      rethrow;
    }
  }
}

/// What became of a file.
enum TransferOutcome {
  /// Moved or copied.
  arrived,

  /// The same photo was there already.
  alreadyThere,

  /// Left where it is, because a different photo has its name. Only with
  /// [ConflictPolicy.skip].
  nameTaken,

  /// See [TransferFile.problem].
  failed,
}

/// A photo file, or a sidecar, on its way to a folder.
class TransferFile {
  TransferFile(this.file, this.folder) : photo = null;

  TransferFile._sidecar(this.file, TransferFile this.photo)
      : folder = photo.folder;

  /// The transfer of all [files] of a photo and of those [sidecars] that fit
  /// one of them, which then go to the same place.
  static List<TransferFile> withSidecars(
    List<TransferFile> files,
    Iterable<File> sidecars,
  ) =>
      [
        ...files,
        for (final sidecar in sidecars)
          if (_photoOf(sidecar, files) case final photo?)
            TransferFile._sidecar(sidecar, photo),
      ];

  /// The file that [sidecar] holds the edits of: the RAW, when several fit.
  static TransferFile? _photoOf(File sidecar, List<TransferFile> files) {
    final fitting =
        files.where((file) => isSidecarOf(sidecar.path, file.file.path));
    return fitting.where((file) => isRaw(file.name)).firstOrNull ??
        fitting.firstOrNull;
  }

  final File file;
  final DestinationFolder folder;

  /// The photo file whose edits this sidecar holds. Null for photo files.
  final TransferFile? photo;

  late final String name = p.basename(file.path);

  /// Null while it has not been this file's turn, and for a sidecar that
  /// stays with its photo.
  TransferOutcome? outcome;

  /// Where the file arrived.
  String? target;

  /// Whether it arrived under a numbered name.
  bool renamed = false;

  /// Why it failed.
  String? problem;

  /// What is in this file's place, by the number in the name.
  final _compared = <int, _Place>{};
}

/// What is in the place that a file would go to.
enum _Place {
  free,
  same,
  different,

  /// The file could not be compared with what is there. It has failed.
  unknown,
}

/// Brings photos into [folders] without ever replacing anything there, keeping
/// the files of each photo together.
class PhotoTransfer {
  PhotoTransfer(
    this.photos, {
    required this.move,
    required this.onConflict,
    required this.source,
    required this.destination,
    required this.folders,
  });

  /// The files of each photo.
  final List<List<TransferFile>> photos;

  /// Whether to move the files rather than copy them.
  final bool move;
  final ConflictPolicy onConflict;
  final Directory source;
  final Directory destination;

  /// The folders in [destination], or that folder itself.
  final List<DestinationFolder> folders;

  bool cancelled = false;

  /// Why the transfer stopped early. Null when it did not.
  String? stoppedReason;

  /// The last copy, on its way to the disk.
  Future<void> _finishing = Future.value();

  /// The files for which it ended with [outcome].
  Iterable<TransferFile> filesThat(TransferOutcome outcome) =>
      photos.expand((files) => files).where((file) => file.outcome == outcome);

  List<FileFailure> get failures => [
        for (final file in filesThat(TransferOutcome.failed))
          FileFailure(path: file.file.path, reason: file.problem!),
      ];

  /// Brings in all [photos], and notes in every [TransferFile] what became of
  /// it.
  ///
  /// Stops only between photos when [shouldCancel] says so. A photo that was
  /// moved by half could lose its other half to a photo of the same name.
  Future<void> run({
    void Function(TransferFile file)? beforeEach,
    bool Function()? shouldCancel,
  }) async {
    try {
      for (final photo in photos) {
        if (shouldCancel != null && shouldCancel()) {
          cancelled = true;
          return;
        }
        int? number;
        for (final (index, file) in photo.indexed) {
          beforeEach?.call(file);
          if (index == 0) number = await _chooseNumber(photo);
          if (stoppedReason == null) await _bring(file, number);
          if (stoppedReason != null) return;
        }
      }
    } finally {
      await _finishing;
    }
  }

  /// The number that all files of [photo] get, 0 meaning their own names.
  /// Null when these are taken and the photo has to stay.
  Future<int?> _chooseNumber(List<TransferFile> photo) async {
    final files = photo.where((file) => file.photo == null).toList();

    // The photo may be there already, perhaps under a number that an earlier
    // run gave it. If only a part of it is, the rest joins that part.
    final numbers = {
      for (final file in files) ...file.folder.numbersOf(stemOf(file.name)),
    };
    int? incomplete;
    for (final number in [0, ...numbers.toList()..sort()]) {
      final found = await _countThere(files, number);
      if (found == files.length) return number;
      if (found > 0) incomplete ??= number;
    }
    if (incomplete != null) return incomplete;

    for (var number = 0;; number++) {
      if (await _isFree(photo, number)) return number;
      if (onConflict == ConflictPolicy.skip) return null;
    }
  }

  /// How many of the [files] that make up a photo are in place under [number].
  /// None, when something else is in the way of any of them.
  Future<int> _countThere(List<TransferFile> files, int number) async {
    var count = 0;
    for (final file in files) {
      final place = await _lookAt(file, number);
      if (place == _Place.different) return 0;
      if (place == _Place.same) count++;
    }
    return count;
  }

  /// Whether [photo] can go under [number] without getting mixed up with
  /// another photo.
  Future<bool> _isFree(List<TransferFile> photo, int number) async {
    // Another photo may use the number for a file that this one does not have.
    // The two would then look like a pair.
    if (number > 0 &&
        photo.any((file) {
          final stem = stemOf(numberedName(file.name, number));
          return folders.any((folder) => folder.hasStem(stem));
        })) {
      return false;
    }
    for (final file in photo) {
      if (await _lookAt(file, number) == _Place.different) return false;
    }
    return true;
  }

  Future<_Place> _lookAt(TransferFile file, int number) async {
    if (file.outcome == TransferOutcome.failed) return _Place.unknown;
    final occupant =
        await file.folder.occupantOf(numberedName(file.name, number));
    if (occupant == null) return _Place.free;
    final known = file._compared[number];
    if (known != null) return known;
    // What is in the way may have come in just before.
    await _finishing;
    try {
      final same =
          await sameContent(file.file, p.join(file.folder.path, occupant));
      return file._compared[number] = same ? _Place.same : _Place.different;
    } on FileSystemException catch (e) {
      await _fail(file, e);
      return _Place.unknown;
    }
  }

  Future<void> _bring(TransferFile file, int? number) async {
    if (_staysWithPhoto(file)) return;
    final isPhotoFile = file.photo == null;
    final place = await _lookAt(file, number ?? 0);
    if (place == _Place.unknown) return;
    if (place == _Place.same) {
      file.outcome = TransferOutcome.alreadyThere;
    } else if (number == null && isPhotoFile) {
      file.outcome = TransferOutcome.nameTaken;
    } else if (place == _Place.free) {
      await _transfer(file, number ?? 0);
    } else {
      file
        ..outcome = TransferOutcome.failed
        ..problem = isPhotoFile
            ? 'Another file has taken its name'
            : 'Other edits of this photo are already there';
    }
  }

  /// Whether [file] is a sidecar whose photo is not going anywhere.
  bool _staysWithPhoto(TransferFile file) => switch (file.photo) {
        null => false,
        TransferFile(outcome: TransferOutcome.arrived) => false,
        TransferFile(outcome: TransferOutcome.alreadyThere) => move,
        _ => true,
      };

  Future<void> _transfer(TransferFile file, int number) async {
    final name = numberedName(file.name, number);
    final target = p.join(file.folder.path, name);
    UnnamedCopy? copy;
    try {
      await file.folder._create();
      if (move) {
        await moveFile(file.file, target);
      } else {
        copy = await UnnamedCopy.of(file.file, target);
      }
    } on FileSystemException catch (e) {
      return _fail(file, e);
    }
    file.folder._add(name);
    file
      ..outcome = TransferOutcome.arrived
      ..target = target
      ..renamed = number > 0;
    if (copy != null) {
      await _finishing;
      _finishing = _finish(file, copy);
    }
  }

  Future<void> _finish(TransferFile file, UnnamedCopy copy) async {
    try {
      await copy.finish();
    } on FileSystemException catch (e) {
      await _fail(file, e);
    }
  }

  Future<void> _fail(TransferFile file, FileSystemException error) async {
    file
      ..outcome = TransferOutcome.failed
      ..target = null
      ..renamed = false
      ..problem = await explainFailure(file.file, error);
    if (isDiskFull(error)) {
      stoppedReason = 'The disk is full. Free some space, then start again. '
          'What is already there will not be copied twice.';
    } else if (!await _isReachable(source)) {
      stoppedReason = 'The folder with the photos is gone. Its drive may have '
          'been disconnected.';
    } else if (!await _isReachable(destination)) {
      stoppedReason = 'The destination folder is gone. Its drive may have been '
          'disconnected.';
    }
  }

  static Future<bool> _isReachable(Directory folder) async {
    try {
      return await folder.exists();
    } on FileSystemException {
      return false;
    }
  }
}
