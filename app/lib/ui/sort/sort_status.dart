import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/constants.dart';
import '../../core/cull_session.dart';
import '../../core/models.dart';
import '../../state/sort_controller.dart';

/// Where the sort of a chosen folder stands: a [SortUiState] together with
/// what the screen concludes from it.
@immutable
class SortStatus {
  const SortStatus._(
    this.state, {
    required this.plan,
    required this.moves,
    required this.earlier,
  });

  /// [last] is what the screen showed before. What it knew about the same
  /// folder stays until there is something newer, so that nothing blinks.
  factory SortStatus(SortUiState state, {SortStatus? last}) {
    if (last?.state.inputPath != state.inputPath) last = null;
    return SortStatus._(
      state,
      plan: _foundNothing(state)
          ? const SortPlan()
          : state.plan ?? (state.planning ? last?.plan : null),
      moves: _movesFiles(state),
      earlier: state.phase == SortPhase.sorting
          ? last?.result ?? last?.earlier
          : null,
    );
  }

  final SortUiState state;

  /// What a sort would do, as far as it is known.
  final SortPlan? plan;

  /// Whether the photos are moved. Otherwise they are copied.
  final bool moves;

  /// What an earlier sort did, while this one deals with what it left.
  final SortResult? earlier;

  String get input => state.inputPath!;
  String get output => state.result?.outputPath ?? state.outputPath ?? input;

  /// What the last sort did, until something else is chosen.
  SortResult? get result => _foundNothing(state) ? null : state.result;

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

  bool get isUnreadable =>
      state.phase == SortPhase.error &&
      plan == null &&
      result == null &&
      !state.planning;

  /// Whether the destination has any of these photos to look at.
  bool get canReview =>
      isSorted ||
      (result != null &&
          (moves || result!.photoCount + result!.alreadyThere > 0));

  /// The photos were gone when it came to it.
  static bool _foundNothing(SortUiState state) =>
      state.phase == SortPhase.empty && state.result?.stoppedReason == null;

  static bool _movesFiles(SortUiState state) {
    if (state.result case final result?) return result.moved;
    try {
      return state.movesFiles;
    } on FileSystemException {
      // Two folders cannot be compared once the drive of one is gone. They
      // were not the same folder before either.
      return false;
    }
  }
}

extension SortResultCounts on SortResult {
  /// How many photos another try would have to deal with: those that failed,
  /// and those that the sort never got to.
  int get remaining => math.max(0, total - photoCount - skipped);

  /// False when the sort ended before every photo had its turn.
  bool get isComplete =>
      remaining <= failures.where((f) => isRaw(f.path) || isJpg(f.path)).length;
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
