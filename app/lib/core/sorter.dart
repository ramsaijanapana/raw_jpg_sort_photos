import 'dart:io';
import 'package:path/path.dart' as p;
import 'constants.dart';
import 'cull_session.dart';
import 'decision_keeper.dart';
import 'models.dart';
import 'path_lock.dart';
import 'photo_names.dart';
import 'photo_transfer.dart';
import 'scanner.dart';

export 'undo_sort.dart';

/// Sorts RAW and JPG files from [input] into [output]/RAW/ and [output]/JPG/.
///
/// When [input] and [output] are the same folder, files are MOVED;
/// otherwise they are COPIED (originals are preserved).
///
/// Nothing is ever overwritten. A photo that is at the destination already
/// stays where it is, and [onConflict] decides about a different photo whose
/// name is taken. All other files are left untouched, except that XMP sidecars
/// come along with their photos when [includeSidecars] is set. When files are
/// moved, that includes sidecars of photos that were moved without them before.
///
/// Returns a [SortResult] describing what happened, failures included: one
/// file that cannot be read or written does not stop the others. Throws a
/// [FileSystemException] when the sort cannot start. While something else
/// brings files into the same folders, the sort waits for its turn.
Future<SortResult> sortPhotos({
  required Directory input,
  required Directory output,
  void Function(SortProgress)? onProgress,
  bool Function()? shouldCancel,
  bool includeSidecars = false,
  ConflictPolicy onConflict = ConflictPolicy.skip,
}) async {
  final inPlace = isSameFolder(input, output);
  final root = inPlace ? input : output;
  SortResult nothing({bool cancelled = false}) => SortResult(
        rawCount: 0,
        jpgCount: 0,
        skipped: 0,
        moved: inPlace,
        outputPath: output.path,
        cancelled: cancelled,
      );
  final lock = await PathLock.ofShoot(root, shouldCancel: shouldCancel);
  if (lock == null) return nothing(cancelled: true);
  try {
    final contents = await _Contents.of(input, inPlace: inPlace);
    final total = contents.photoFiles.length;
    final lateEdits =
        includeSidecars ? contents.lateEdits : const <_LateEdits>[];
    if (total == 0 && lateEdits.isEmpty) return nothing();

    await root.create(recursive: true);
    final raws = await DestinationFolder.open(p.join(root.path, 'RAW'));
    final jpgs = await DestinationFolder.open(p.join(root.path, 'JPG'));
    final decisions = await DecisionKeeper.of(
      root,
      others: [Directory(raws.path), Directory(jpgs.path)],
    );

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
        for (final (:edits, :folder) in lateEdits)
          [
            if (folder == null)
              TransferFile(edits, raws)
                ..outcome = TransferOutcome.failed
                ..problem = 'It’s not clear which photo these edits belong to'
            else
              TransferFile(edits, folder == 'RAW' ? raws : jpgs),
          ],
      ],
      move: inPlace,
      onConflict: onConflict,
      source: input,
      destination: root,
      folders: [raws, jpgs],
    );
    var current = 0, rawsDone = 0, jpgsDone = 0;
    TransferFile? last;
    await transfer.run(
      beforeEach: (file) {
        if (file.isEdits) return;
        if (last?.isThere ?? false) {
          last!.folder == raws ? rawsDone++ : jpgsDone++;
        }
        last = file;
        onProgress?.call(
          SortProgress(
            current: ++current,
            total: total,
            fileName: file.name,
            rawsDone: rawsDone,
            jpgsDone: jpgsDone,
          ),
        );
      },
      shouldCancel: shouldCancel,
    );

    final arrived = transfer.filesThat(TransferOutcome.arrived).toList();
    final photosArrived = arrived.where((file) => !file.isEdits);
    final photosThere = transfer
        .filesThat(TransferOutcome.alreadyThere)
        .where((file) => !file.isEdits);
    final conflicts = [
      for (final file in transfer.filesThat(TransferOutcome.nameTaken))
        file.file.path,
    ];
    final moves = [
      if (inPlace)
        for (final file in arrived)
          FileMove(
            from: file.file.path,
            to: file.target!,
            editsBefore: file.editsBefore,
          ),
    ];
    final decisionProblems = await decisions.follow(
      moved: moves,
      copied: [
        if (!inPlace)
          for (final file in [...photosArrived, ...photosThere])
            FileMove(from: file.file.path, to: file.target!),
      ],
      source: inPlace ? null : input,
    );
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
      failures: [...transfer.failures, ...decisionProblems],
      moves: moves,
      total: total,
      stoppedReason: transfer.stoppedReason,
    );
  } finally {
    lock.release();
  }
}

/// Works out what [sortPhotos] would do, without touching anything.
///
/// Throws a [FileSystemException] when [input] cannot be read.
Future<SortPlan> planSort({
  required Directory input,
  required Directory output,
}) async {
  final contents =
      await _Contents.of(input, inPlace: isSameFolder(input, output));
  final raws = await DestinationFolder.open(p.join(output.path, 'RAW'));
  final jpgs = await DestinationFolder.open(p.join(output.path, 'JPG'));

  var rawCount = 0, clashes = 0;
  for (final file in contents.photoFiles) {
    if (isRaw(file.path)) rawCount++;
    final folder = isRaw(file.path) ? raws : jpgs;
    if (await folder.occupantOf(p.basename(file.path)) != null) clashes++;
  }
  final sidecars = [
    for (final photo in contents.photos) ...photo.sidecars,
    for (final (:edits, folder: _) in contents.lateEdits) edits,
  ];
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

/// An XMP file whose photo was sorted without it.
///
/// It belongs into [folder], `RAW` or `JPG`. Null when it can be of more than
/// one photo.
typedef _LateEdits = ({File edits, String? folder});

/// What a sort finds in the folder it is given.
class _Contents {
  _Contents._(this.photos, this.lateEdits, this.otherCount);

  /// Lists [folder]. When the sort is [inPlace], its photos go into `RAW/` and
  /// `JPG/` inside of it, and some may be there already.
  static Future<_Contents> of(Directory folder, {required bool inPlace}) async {
    final byStem = <String, List<File>>{};
    var others = 0;
    final entities = await folder.list(followLinks: false).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (entity is File && (isPhoto(name) || isSidecar(name))) {
        (byStem[stemOf(name)] ??= []).add(entity);
      } else if (!_isHidden(name) &&
          !isCullSessionFile(name) &&
          !await _isFolder(entity)) {
        others++;
      }
    }

    final photos = <_Photo>[];
    // The XMP files without a RAW next to them, and the photo they fit if any.
    final loose = <File, _Photo?>{};
    for (final files in _joinIgnoringCase(byStem)) {
      final photo = _Photo()..files.addAll(files.where((f) => isPhoto(f.path)));
      if (photo.files.isNotEmpty) photos.add(photo);
      for (final sidecar in files.where((file) => isSidecar(file.path))) {
        final fitting =
            photo.files.where((file) => isSidecarOf(sidecar.path, file.path));
        if (fitting.any((file) => isRaw(file.path))) {
          photo.sidecars.add(sidecar);
        } else {
          loose[sidecar] = fitting.isEmpty ? null : photo;
        }
      }
    }

    final late = inPlace && loose.isNotEmpty
        ? await _sortedWithoutEdits(folder)
        : const <String, String?>{};
    final lateEdits = <_LateEdits>[];
    loose.forEach((sidecar, photo) {
      if (late.containsKey(sidecar.path)) {
        lateEdits.add((edits: sidecar, folder: late[sidecar.path]));
      } else if (photo != null) {
        photo.sidecars.add(sidecar);
      } else if (!_isHidden(p.basename(sidecar.path))) {
        others++;
      }
    });
    return _Contents._(photos, lateEdits, others);
  }

  /// Finds the photos in `RAW/` and `JPG/` whose edits are still in [folder],
  /// the way the review finds them.
  ///
  /// Returns the [_LateEdits.folder] of every such XMP file by its path.
  static Future<Map<String, String?>> _sortedWithoutEdits(
    Directory folder,
  ) async {
    final photos = await scanPhotos(folder);
    bool isSorted(File file) => !p.equals(p.dirname(file.path), folder.path);
    // Next to an IMG_1 (1), an IMG_1 may just as well not be the photo that
    // had this name when the edits were made.
    final uncertain = {
      for (final photo in photos)
        if (isSorted(photo.primary))
          ?numberIn(photo.stem.toLowerCase())?.stem,
    };
    return {
      for (final photo in photos)
        for (final sidecar in photo.sidecars)
          // The RAW, when both files of the photo fit.
          if ([photo.raw, photo.jpg]
                  .nonNulls
                  .where((file) => isSidecarOf(sidecar.path, file.path))
                  .firstOrNull
              case final file? when isSorted(file))
            sidecar.path: uncertain.contains(photo.stem.toLowerCase())
                ? null
                : p.basename(p.dirname(file.path)),
    };
  }

  final List<_Photo> photos;

  /// Only when the sort is in place.
  final List<_LateEdits> lateEdits;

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
