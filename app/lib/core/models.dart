import 'dart:io';

/// Decision flag for a photo during culling.
enum CullFlag { undecided, keep, skip }

/// One photo in a shoot: a RAW file, a JPG, or both when the camera wrote a
/// pair. At least one of [raw] and [jpg] is always present.
class PhotoPair {
  /// File name without extension, for display.
  final String stem;

  /// Identifies this photo within its folder. Decisions are stored under it.
  ///
  /// Equal to [stem] except when two different photos share a stem, where the
  /// later ones get their path relative to the folder instead (for example
  /// `RAW/IMG_0001.ARW`), so that each keeps its own decision.
  final String id;

  final File? raw;
  final File? jpg;

  /// XMP edit files that belong to this photo.
  final List<File> sidecars;

  const PhotoPair({
    required this.stem,
    String? id,
    this.raw,
    this.jpg,
    this.sidecars = const [],
  })  : id = id ?? stem,
        assert(raw != null || jpg != null, 'a photo needs at least one file');

  /// The file that represents this photo: the RAW when there is one.
  File get primary => raw ?? jpg!;

  bool get isPair => raw != null && jpg != null;

  @override
  String toString() =>
      'PhotoPair(id: $id, raw: ${raw?.path}, jpg: ${jpg?.path})';
}

/// Progress update emitted while files are sorted, restored or exported.
class SortProgress {
  final int current;
  final int total;
  final String fileName;

  /// How many RAW files and JPGs have arrived so far: in `RAW/` and `JPG/`, or
  /// back where they came from. Not counted in an export.
  final int rawsDone;
  final int jpgsDone;

  const SortProgress({
    required this.current,
    required this.total,
    required this.fileName,
    this.rawsDone = 0,
    this.jpgsDone = 0,
  });

  @override
  String toString() => 'SortProgress($current/$total, $fileName)';
}

/// What to do when a *different* photo with the same name is already at the
/// destination. Nothing is ever overwritten under either policy.
enum ConflictPolicy {
  /// Leave the new photo where it is and report it.
  skip,

  /// Bring it in under a numbered name, such as `IMG_0001 (1).ARW`.
  keepBoth,
}

/// A file that could not be processed, with a reason fit to show a person.
class FileFailure {
  final String path;
  final String reason;

  const FileFailure({required this.path, required this.reason});

  @override
  String toString() => 'FileFailure($path: $reason)';
}

/// One completed move, kept so that a sort can be undone.
class FileMove {
  final String from;
  final String to;

  /// XMP files that were next to [to] before this photo was, although their
  /// names fit it, and when each of them was last changed. Undoing the move
  /// leaves them where they are, unless they were changed for this photo.
  final Map<String, DateTime> editsBefore;

  const FileMove({
    required this.from,
    required this.to,
    this.editsBefore = const {},
  });

  @override
  String toString() => 'FileMove($from -> $to)';
}

/// What a sort would do to a folder, worked out before anything is touched.
class SortPlan {
  final int rawCount;
  final int jpgCount;

  /// XMP sidecars whose photo is part of the sort, or was sorted without them
  /// before. The latter can be there without any photo.
  final int sidecarCount;

  /// Files that will be left alone, except hidden ones and the app's own.
  final int otherCount;

  /// Photos whose name is already taken at the destination.
  final int nameClashes;

  /// Combined size of the RAW, JPG and sidecar files.
  final int totalBytes;

  /// Photos already inside `RAW/` and `JPG/` at the destination.
  final int alreadySorted;

  const SortPlan({
    this.rawCount = 0,
    this.jpgCount = 0,
    this.sidecarCount = 0,
    this.otherCount = 0,
    this.nameClashes = 0,
    this.totalBytes = 0,
    this.alreadySorted = 0,
  });

  int get photoCount => rawCount + jpgCount;
  bool get isEmpty => photoCount == 0;

  @override
  String toString() =>
      'SortPlan(raw: $rawCount, jpg: $jpgCount, sidecars: $sidecarCount, '
      'other: $otherCount, clashes: $nameClashes, bytes: $totalBytes, '
      'alreadySorted: $alreadySorted)';
}

/// Result returned after sorting completes.
class SortResult {
  final int rawCount;
  final int jpgCount;

  /// Photos left in place because their name was taken: the ones that are
  /// already there ([skipped] minus [conflicts]) plus the [conflicts].
  final int skipped;
  final bool moved;
  final String outputPath;

  /// True when the sort was cancelled before all files were processed.
  final bool cancelled;

  /// XMP sidecars brought along with their photos.
  final int sidecarCount;

  /// Photos brought in under a numbered name ([ConflictPolicy.keepBoth]).
  final int renamed;

  /// Paths of photos left in place because a *different* photo already has
  /// their name at the destination.
  final List<String> conflicts;

  /// Files that could not be processed. The rest of the sort still ran.
  final List<FileFailure> failures;

  /// Every move made, in order. Empty when files were copied.
  final List<FileMove> moves;

  /// How many RAW and JPG files the sort set out to process.
  final int total;

  /// Set when the sort had to stop early, for example on a full disk.
  final String? stoppedReason;

  const SortResult({
    required this.rawCount,
    required this.jpgCount,
    required this.skipped,
    required this.moved,
    required this.outputPath,
    this.cancelled = false,
    this.sidecarCount = 0,
    this.renamed = 0,
    this.conflicts = const [],
    this.failures = const [],
    this.moves = const [],
    this.total = 0,
    this.stoppedReason,
  });

  int get photoCount => rawCount + jpgCount;

  /// Photos that were already at the destination.
  int get alreadyThere => skipped - conflicts.length;

  bool get canUndo => moved && moves.isNotEmpty;

  @override
  String toString() =>
      'SortResult(raw: $rawCount, jpg: $jpgCount, skipped: $skipped, '
      'moved: $moved, output: $outputPath, cancelled: $cancelled, '
      'sidecars: $sidecarCount, renamed: $renamed, '
      'conflicts: ${conflicts.length}, failures: ${failures.length}, '
      'total: $total, stopped: $stoppedReason)';
}

/// Result of putting the files of a sort back where they came from.
class UndoResult {
  /// How many of the files that the sort had moved are back.
  final int restored;

  /// XMP edits that were added after the sort and went along with their
  /// photos. Not part of [restored].
  final int sidecarCount;

  final List<FileFailure> failures;

  const UndoResult({
    required this.restored,
    this.sidecarCount = 0,
    this.failures = const [],
  });

  @override
  String toString() =>
      'UndoResult(restored: $restored, sidecars: $sidecarCount, '
      'failures: ${failures.length})';
}

/// Result returned after exporting kept photos.
class ExportResult {
  /// Files copied, sidecars included.
  final int copied;
  final String outputPath;

  /// Files that were at the destination already, byte for byte.
  final int alreadyThere;

  /// Photos copied under a numbered name because a different photo at the
  /// destination already had theirs.
  final int renamed;

  /// Files that could not be copied, missing originals included.
  final List<FileFailure> failures;

  final bool cancelled;

  /// Set when the export had to stop early, for example on a full disk.
  final String? stoppedReason;

  const ExportResult({
    required this.copied,
    required this.outputPath,
    this.alreadyThere = 0,
    this.renamed = 0,
    this.failures = const [],
    this.cancelled = false,
    this.stoppedReason,
  });

  @override
  String toString() =>
      'ExportResult(copied: $copied, output: $outputPath, '
      'alreadyThere: $alreadyThere, renamed: $renamed, '
      'failures: ${failures.length}, cancelled: $cancelled, '
      'stopped: $stoppedReason)';
}
