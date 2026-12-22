import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/cull_session.dart';
import '../../core/models.dart';
import '../../core/photo_names.dart';
import '../../state/sort_controller.dart';

export '../../state/sort_runs.dart' show SortResultCounts;

/// Where the sort of a chosen folder stands: a [SortUiState] together with
/// what the screen concludes from it.
@immutable
class SortStatus {
  const SortStatus(this.state);

  final SortUiState state;

  /// What a sort would do, as far as it is known.
  SortPlan? get plan => state.plan;

  /// Whether the photos are moved. Otherwise they are copied.
  bool get moves => result?.moved ?? state.movesFiles;

  String get input => state.inputPath!;
  String get output => result?.outputPath ?? state.outputPath ?? input;

  /// What was done so far, until something else is chosen.
  SortResult? get result => state.result;

  /// What went wrong in the last sort, or in taking it back.
  List<FileFailure> get failures => state.phase == SortPhase.undone
      ? state.undo!.failures
      : result?.failures ?? const [];

  /// How many photos would be brought in, at the most: all of them, unless
  /// those whose name is already taken are to stay where they are.
  int get arriving => state.onConflict == ConflictPolicy.skip
      ? plan!.photoCount - plan!.nameClashes
      : plan!.photoCount;

  /// True when [arriving] may be fewer in the end. A name can be taken by the
  /// very same photo, which is not brought in twice, or by a different one,
  /// which can also hold up the other half of a RAW and JPG pair. Only a look
  /// into the files while sorting tells.
  bool get mayBeFewer => plan!.nameClashes > 0;

  /// True when all that is left to do is to find out whether the photos that
  /// are already there are the same ones.
  bool get onlyCompares => plan != null && !plan!.isEmpty && arriving == 0;

  /// The folder was sorted before and nothing new came in.
  bool get isSorted =>
      result == null &&
      moves &&
      plan != null &&
      plan!.isEmpty &&
      plan!.alreadySorted > 0;

  /// True when there is nothing left to choose, only what to do next.
  bool get isSettled => !state.busy && (result != null || isSorted);

  /// One of the folders can't be used, and nobody is looking again right now.
  bool get isUnusable => state.phase == SortPhase.error && !state.planning;

  /// Whether the destination has any of these photos to look at.
  bool get canReview =>
      isSorted ||
      (result != null &&
          (moves || result!.photoCount + result!.alreadyThere > 0));

  /// Whether another sort could deal with any of the [failures]. Edits that
  /// were left behind when their photo was moved do not come up again.
  bool get canRetry =>
      !moves || failures.any((failure) => isPhoto(failure.path));
}

extension FailureKinds on List<FileFailure> {
  /// Photos and edits that are not where they should be.
  List<FileFailure> get ofFiles =>
      [for (final failure in this) if (!_isDecisions(failure)) failure];

  /// The decisions made in Review, when they could not follow their photos.
  List<FileFailure> get ofDecisions =>
      [for (final failure in this) if (_isDecisions(failure)) failure];

  static bool _isDecisions(FileFailure failure) =>
      p.basename(failure.path) == cullSessionFileName;
}
