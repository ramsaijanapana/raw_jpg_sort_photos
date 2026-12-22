import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../core/constants.dart';
import '../core/models.dart';
import '../core/photo_names.dart';

extension SortResultCounts on SortResult {
  /// True when the sort found nothing to do.
  bool get isEmpty => total == 0 && sidecarCount == 0 && failures.isEmpty;

  /// How many photos another try would have to deal with: those that failed,
  /// and those that the sort never got to.
  int get remaining => math.max(0, total - photoCount - skipped);

  /// False when the sort ended before every photo had its turn.
  bool get isComplete =>
      remaining <= failures.where((f) => isPhoto(f.path)).length;
}

/// What became of the photos in a folder, in one sort or in several of which
/// each dealt with what the one before had left.
class SortRuns {
  /// [reached] has the names of the photo files that had their turn, in order.
  SortRuns(SortResult result, Set<String> reached)
      : this._(result, _doneIn(result, reached), _leftBy(result));

  SortRuns._(this.result, this._done, this.photosLeft);

  /// All of it together.
  final SortResult result;

  /// How many photo files were still in the folder at the end.
  final int photosLeft;

  /// The names of those among them that need no further turn, because they
  /// were copied or had been at the destination before.
  final Set<String> _done;

  static int _leftBy(SortResult result) =>
      result.total - (result.moved ? result.photoCount : 0);

  static Set<String> _doneIn(SortResult result, Set<String> reached) {
    final open = {
      ...result.conflicts.map(p.basename),
      ..._photosThatFailed(result),
    };
    final gone = {for (final move in result.moves) p.basename(move.from)};
    return _settledIn(result, reached).difference(open).difference(gone);
  }

  /// The names of the photo files that came to an end, good or bad.
  static Set<String> _settledIn(SortResult result, Set<String> reached) {
    final failed = _photosThatFailed(result);
    final settled = {...reached, ...failed};
    // When a drive goes, the last photo may not come to any end.
    if (settled.length > result.photoCount + result.skipped + failed.length) {
      settled.remove(reached.last);
    }
    return settled;
  }

  static Set<String> _photosThatFailed(SortResult result) => {
        for (final failure in result.failures)
          if (isPhoto(failure.path)) p.basename(failure.path),
      };

  /// The same with the [next] sort, for which [reached] has the names again.
  SortRuns followedBy(SortResult next, Set<String> reached) {
    final first = result;
    final endedEarly = next.cancelled || next.stoppedReason != null;
    final failedNow = _photosThatFailed(next);
    final hadTurn = _settledIn(next, reached);
    final photosWithTurn = {...reached.map(_photoOf)};

    // What is known of a file holds until its next turn, if it gets one. After
    // a sort that came to its end, all others are gone from the folder.
    bool stillHolds(String path) =>
        endedEarly &&
        (isPhoto(path)
            ? !hadTurn.contains(p.basename(path))
            : !photosWithTurn.contains(_photoOf(path)));

    // A photo that got to the destination is there, even if it can’t be read
    // when its turn comes again.
    final stillDone = {
      for (final name in _done)
        if (stillHolds(name) || failedNow.contains(name)) name,
    };
    final failures = [
      for (final failure in next.failures)
        if (!stillDone.contains(p.basename(failure.path))) failure,
    ];

    final settledNow = {
      for (final move in next.moves) move.from,
      for (final failure in next.failures) failure.path,
    };
    bool isStillWrong(FileFailure failure) {
      final path = failure.path;
      if (isPhoto(path)) return stillHolds(path);
      if (isSidecar(path)) {
        // Edits whose photo was moved without them are on their own. The next
        // sort takes them along or says why not, if it gets that far.
        return first.moved ? !settledNow.contains(path) : stillHolds(path);
      }
      // Decisions that were lost stay lost.
      return next.failures.every((other) => other.reason != failure.reason);
    }

    final conflicts = [...first.conflicts.where(stillHolds), ...next.conflicts];

    // Photos that were copied stay in the folder. The next sort comes across
    // them and counts them among those that were there already.
    final copiedBefore = first.moved ? 0 : first.photoCount;
    final alreadyThere =
        math.max(0, next.alreadyThere + stillDone.length - copiedBefore);
    final skipped = alreadyThere + conflicts.length;
    final stillInTheWay = conflicts.length - next.conflicts.length;
    final remaining =
        math.max(0, next.remaining - stillDone.length - stillInTheWay);

    return SortRuns._(
      SortResult(
        rawCount: first.rawCount + next.rawCount,
        jpgCount: first.jpgCount + next.jpgCount,
        skipped: skipped,
        moved: next.moved,
        outputPath: next.outputPath,
        cancelled: next.cancelled,
        sidecarCount: first.sidecarCount + next.sidecarCount,
        renamed: first.renamed + next.renamed,
        conflicts: conflicts,
        failures: [...first.failures.where(isStillWrong), ...failures],
        moves: [
          ...{
            // A photo that was put back by hand and moved once more can only
            // return to its place once.
            for (final move in first.moves.followedBy(next.moves)) move.to: move,
          }.values,
        ],
        total: first.photoCount + next.photoCount + skipped + remaining,
        stoppedReason: next.stoppedReason,
      ),
      stillDone..addAll(_doneIn(next, reached)),
      _leftBy(next),
    );
  }

  /// The same for all files of a photo, whose names can differ in case.
  static String _photoOf(String path) => stemOf(path).toLowerCase();
}
