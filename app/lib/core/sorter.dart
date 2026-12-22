import 'dart:io';
import 'package:path/path.dart' as p;
import 'constants.dart';
import 'decision_keeper.dart';
import 'file_transfer.dart';
import 'models.dart';
import 'photo_names.dart';
import 'photo_transfer.dart';

/// Sorts RAW and JPG files from [input] into [output]/RAW/ and [output]/JPG/.
///
/// When [input] and [output] are the same folder, files are MOVED;
/// otherwise they are COPIED (originals are preserved).
///
/// Nothing is ever overwritten. A photo that is at the destination already
/// stays where it is, and [onConflict] decides about a different photo whose
/// name is taken. All other files are left untouched, except that XMP sidecars
/// come along with their photos when [includeSidecars] is set.
///
/// Returns a [SortResult] describing what happened, failures included: one
/// file that cannot be read or written does not stop the others. Throws a
/// [FileSystemException] when the sort cannot start.
Future<SortResult> sortPhotos({
  required Directory input,
  required Directory output,
  void Function(SortProgress)? onProgress,
  bool Function()? shouldCancel,
  bool includeSidecars = false,
  ConflictPolicy onConflict = ConflictPolicy.skip,
}) async {
  final contents = await _Contents.of(input);
  final inPlace = isSameFolder(input, output);
  final total = contents.photoFiles.length;
  if (total == 0) {
    return SortResult(
      rawCount: 0,
      jpgCount: 0,
      skipped: 0,
      moved: inPlace,
      outputPath: output.path,
    );
  }

  final root = inPlace ? input : output;
  await root.create(recursive: true);
  final raws = await DestinationFolder.open(p.join(root.path, 'RAW'));
  final jpgs = await DestinationFolder.open(p.join(root.path, 'JPG'));
  final decisions = await DecisionKeeper.of(root);

  final transfer = PhotoTransfer(
    [
      for (final photo in contents.photos)
        TransferFile.withSidecars(
          [
            for (final file in photo.files)
              TransferFile(file, isRaw(file.path) ? raws : jpgs),
          ],
          includeSidecars ? photo.sidecars : const [],
        ),
    ],
    move: inPlace,
    onConflict: onConflict,
    source: input,
    destination: root,
    folders: [raws, jpgs],
  );
  var current = 0;
  await transfer.run(
    beforeEach: (file) {
      if (file.photo != null) return;
      current++;
      onProgress?.call(
        SortProgress(current: current, total: total, fileName: file.name),
      );
    },
    shouldCancel: shouldCancel,
  );

  final arrived = transfer.filesThat(TransferOutcome.arrived).toList();
  final photosArrived = arrived.where((file) => file.photo == null);
  final photosThere = transfer
      .filesThat(TransferOutcome.alreadyThere)
      .where((file) => file.photo == null);
  final conflicts = [
    for (final file in transfer.filesThat(TransferOutcome.nameTaken))
      file.file.path,
  ];
  final moves = [
    if (inPlace)
      for (final file in arrived)
        FileMove(from: file.file.path, to: file.target!),
  ];
  return SortResult(
    rawCount: photosArrived.where((file) => file.folder == raws).length,
    jpgCount: photosArrived.where((file) => file.folder == jpgs).length,
    skipped: photosThere.length + conflicts.length,
    moved: inPlace,
    outputPath: output.path,
    cancelled: transfer.cancelled,
    sidecarCount: arrived.length - photosArrived.length,
    renamed: photosArrived.where((file) => file.renamed).length,
    conflicts: conflicts,
    failures: [...transfer.failures, ...await decisions.follow(moves)],
    moves: moves,
    total: total,
    stoppedReason: transfer.stoppedReason,
  );
}

/// Works out what [sortPhotos] would do, without touching anything.
///
/// Throws a [FileSystemException] when [input] cannot be read.
Future<SortPlan> planSort({
  required Directory input,
  required Directory output,
}) async {
  final contents = await _Contents.of(input);
  final raws = await DestinationFolder.open(p.join(output.path, 'RAW'));
  final jpgs = await DestinationFolder.open(p.join(output.path, 'JPG'));

  var rawCount = 0, clashes = 0;
  for (final file in contents.photoFiles) {
    if (isRaw(file.path)) rawCount++;
    final folder = isRaw(file.path) ? raws : jpgs;
    if (await folder.occupantOf(p.basename(file.path)) != null) clashes++;
  }
  final sidecars = contents.photos.expand((photo) => photo.sidecars);
  final sizes =
      await Future.wait([...contents.photoFiles, ...sidecars].map(_sizeOf));
  return SortPlan(
    rawCount: rawCount,
    jpgCount: contents.photoFiles.length - rawCount,
    sidecarCount: sidecars.length,
    otherCount: contents.otherCount,
    nameClashes: clashes,
    totalBytes: sizes.fold(0, (sum, size) => sum + size),
    alreadySorted: raws.photosFound + jpgs.photosFound,
  );
}

Future<int> _sizeOf(File file) async {
  try {
    return await file.length();
  } on FileSystemException {
    // Deleted since the folder was listed. The sort will say so.
    return 0;
  }
}

/// Puts every file that [result] moved back where it came from.
///
/// Never overwrites: a file whose original place has been taken since stays
/// where it is and is reported in [UndoResult.failures].
Future<UndoResult> undoSort(
  SortResult result, {
  void Function(SortProgress)? onProgress,
}) async {
  if (result.moves.isEmpty) return const UndoResult(restored: 0);
  final folder = Directory(p.dirname(result.moves.first.from));
  final decisions = await DecisionKeeper.of(folder);
  final restored = <FileMove>[];
  final failures = <FileFailure>[];
  var folderGone = false;
  for (final (index, move) in result.moves.reversed.indexed) {
    if (!folderGone) {
      onProgress?.call(
        SortProgress(
          current: index + 1,
          total: result.moves.length,
          fileName: p.basename(move.from),
        ),
      );
    }
    final problem = folderGone
        ? 'The folder is gone. Its drive may have been disconnected'
        : await _putBack(move);
    if (problem == null) {
      restored.add(FileMove(from: move.to, to: move.from));
    } else {
      failures.add(FileFailure(path: move.to, reason: problem));
      folderGone = folderGone || !await folder.exists();
    }
  }

  for (final name in const ['RAW', 'JPG']) {
    await _removeIfEmpty(Directory(p.join(folder.path, name)));
  }
  return UndoResult(
    restored: restored.length,
    failures: [...failures, ...await decisions.follow(restored)],
  );
}

/// Returns null, or why [move] could not be taken back.
Future<String?> _putBack(FileMove move) async {
  final file = File(move.to);
  try {
    final type = await FileSystemEntity.type(move.from, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      return 'Another file has taken its old place';
    }
    await moveFile(file, move.from);
    return null;
  } on FileSystemException catch (e) {
    return explainFailure(file, e);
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

/// Whether [a] and [b] are the same folder, however they are written.
///
/// Sorting from a folder into itself moves the files instead of copying them.
bool isSameFolder(Directory a, Directory b) {
  if (p.equals(a.path, b.path)) return true;
  try {
    return FileSystemEntity.identicalSync(
      a.resolveSymbolicLinksSync(),
      b.resolveSymbolicLinksSync(),
    );
  } on FileSystemException {
    // One of them does not exist.
    return false;
  }
}

/// The files of one photo that lie next to each other.
class _Photo {
  /// RAW and JPG files.
  final files = <File>[];

  /// XMP files that hold edits of one of the [files].
  final sidecars = <File>[];
}

/// What a sort finds in the folder it is given.
class _Contents {
  _Contents._(this.photos, this.otherCount);

  static Future<_Contents> of(Directory folder) async {
    final byStem = <String, List<File>>{};
    var others = 0;
    final entities = await folder.list(followLinks: false).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (entity is File && (isPhoto(name) || isSidecar(name))) {
        (byStem[stemOf(name)] ??= []).add(entity);
      } else if (!await _isFolder(entity) && !_isHidden(name)) {
        others++;
      }
    }

    final photos = <_Photo>[];
    for (final files in _joinIgnoringCase(byStem)) {
      final photo = _Photo()..files.addAll(files.where((f) => isPhoto(f.path)));
      for (final sidecar in files.where((file) => isSidecar(file.path))) {
        if (photo.files.any((file) => isSidecarOf(sidecar.path, file.path))) {
          photo.sidecars.add(sidecar);
        } else if (!_isHidden(p.basename(sidecar.path))) {
          others++;
        }
      }
      if (photo.files.isNotEmpty) photos.add(photo);
    }
    return _Contents._(photos, others);
  }

  final List<_Photo> photos;

  /// Files that stay where they are.
  final int otherCount;

  late final photoFiles = [for (final photo in photos) ...photo.files];

  /// Joins the files of `IMG_1` with those of `img_1`: programs that process
  /// photos do not always keep the case of a name.
  ///
  /// On a drive that minds case, both can have a file `IMG_1.ARW`. Then they
  /// are two photos and stay apart.
  static List<List<File>> _joinIgnoringCase(Map<String, List<File>> byStem) {
    String key(File file) => p.basename(file.path).toLowerCase();
    final joined = <String, List<List<File>>>{};
    for (final MapEntry(key: stem, value: files) in byStem.entries) {
      final names = files.map(key).toSet();
      final sameStem = joined[stem.toLowerCase()] ??= [];
      final match = sameStem
          .where((others) => !others.map(key).any(names.contains))
          .firstOrNull;
      match == null ? sameStem.add(files) : match.addAll(files);
    }
    return [...joined.values.expand((photos) => photos)];
  }

  static Future<bool> _isFolder(FileSystemEntity entity) async =>
      entity is Directory ||
      entity is Link && await FileSystemEntity.isDirectory(entity.path);

  static bool _isHidden(String name) => name.startsWith('.');
}
