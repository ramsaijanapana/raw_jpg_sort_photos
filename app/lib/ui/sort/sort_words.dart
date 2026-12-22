import 'package:path/path.dart' as p;

import '../../core/models.dart';
import '../../state/sort_controller.dart';
import '../counts.dart';
import 'sort_status.dart';

export '../counts.dart';

// ---------------------------------------------------------------------------
// Counts, sizes and names
// ---------------------------------------------------------------------------

/// A photo is often two files here, a RAW and a JPG, and one in Review. To
/// count these files as photos would make half of them seem to disappear.
String files(int count) => countOf(count, 'file');
String edits(int count) => countOf(count, 'XMP edit');

/// Picks the word that goes with [count].
String _for(int count, String one, String many) => count == 1 ? one : many;

/// `143 MB`, `24.3 GB`: in thousands, the way cards and drives are labeled.
String formatBytes(int bytes) {
  if (bytes < 1000) return countOf(bytes, 'byte');
  const units = ['KB', 'MB', 'GB', 'TB', 'PB'];
  var size = bytes / 1000;
  var unit = 0;
  // 999.95 MB would print as "1000 MB".
  while (size >= 999.5 && unit < units.length - 1) {
    size /= 1000;
    unit++;
  }
  final digits = size < 99.95 && unit > 0 ? 1 : 0;
  return '${size.toStringAsFixed(digits)} ${units[unit]}';
}

/// The name a person knows a folder or file by.
String nameOf(String path) => p.basename(path);

/// The same inside a sentence, where a name such as `Coast and forest` has to
/// stand out from the words around it.
String _quoted(String path) => '“${nameOf(path)}”';

// ---------------------------------------------------------------------------
// The sort in words
// ---------------------------------------------------------------------------

/// Something to say, and what is worth adding to it.
typedef Words = ({String title, String? detail});

extension SortWords on SortStatus {
  /// What the main button does, named by its outcome.
  String get actionLabel {
    final verb = moves ? 'Move' : 'Copy';
    final plan = this.plan;
    if (plan == null) return '$verb photos';
    if (onlyEdits) return 'Move ${edits(plan.sidecarCount)}';
    if (plan.isEmpty) return 'Nothing to sort';
    if (onlyCompares) return 'Compare ${files(plan.photoCount)}';
    return '$verb ${mayBeFewer ? 'up to ' : ''}${files(arriving)}';
  }

  /// The news: what will happen, is happening or has happened.
  Words get headline => switch (state.phase) {
        SortPhase.sorting => _running,
        SortPhase.undoing => (title: 'Putting everything back', detail: null),
        SortPhase.undone => (title: _undone(state.undo!), detail: null),
        _ when result != null => _report(result!),
        _ when plan != null => _prospect(plan!),
        _ when isUnusable => _split(state.message!),
        _ => (title: 'Looking through the folder', detail: _consequence),
      };

  /// What a sort means for the folder. Stays the same from the first look at
  /// it until the photos have arrived, so that nothing below jumps.
  String get _consequence {
    final folder = _quoted(input);
    if (!moves) return '$folder stays as it is.';
    return _for(
      plan?.photoCount ?? 0,
      'The photo goes into a subfolder of $folder.',
      'The photos go into subfolders of $folder.',
    );
  }

  String get _destination => moves ? 'RAW and JPG' : _quoted(output);

  // ---- Before ---------------------------------------------------------------

  Words _prospect(SortPlan plan) {
    if (onlyEdits) {
      final count = plan.sidecarCount;
      return (
        title: '${edits(count)} ${_for(count, 'is', 'are')} left to sort',
        detail: _for(
          count,
          'The photo is already sorted. The edit goes next to it.',
          'The photos are already sorted. The edits go next to them.',
        ),
      );
    }
    if (isSorted) {
      return (
        title: 'Everything here is sorted',
        detail: '${files(plan.alreadySorted)} '
            '${_for(plan.alreadySorted, 'is', 'are')} already in RAW and JPG.',
      );
    }
    if (plan.isEmpty) {
      return (
        title: 'No photos directly in this folder',
        detail: 'Photo Sorter looks for RAW and JPG files in the folder '
            'itself, not in its subfolders. Choose the folder that holds the '
            'photos.',
      );
    }
    final done = moves ? 'moved' : 'copied';
    if (onlyCompares) {
      return (
        title: 'No photos will be $done',
        detail: plan.photoCount == 1
            ? 'Its name is already taken in $_destination. Compare the photo '
                'to see whether it is really there.'
            : 'All ${formatCount(plan.photoCount)} names are already taken in '
                '$_destination. Compare the photos to see which of them are '
                'really there.',
      );
    }
    return (
      title: '${mayBeFewer ? 'Up to ' : ''}'
          '${arriving < plan.photoCount ? '${formatCount(arriving)} of ' : ''}'
          '${files(plan.photoCount)} will be $done',
      detail: _consequence,
    );
  }

  /// Leaves the number to the progress. A sort that deals with what the last
  /// one left has fewer photos ahead of it than the plan says.
  Words get _running => (
        title: onlyEdits
            ? 'Moving XMP edits'
            : onlyCompares
                ? 'Comparing photos'
                : moves
                    ? 'Moving photos'
                    : 'Copying photos',
        detail: plan == null || result != null
            ? _consequence
            : _prospect(plan!).detail,
      );

  /// What happens to photos whose name is already taken.
  String? get clashNote {
    final count = plan?.nameClashes ?? 0;
    if (count == 0 || onlyCompares) return null;
    final what = switch (state.onConflict) {
      ConflictPolicy.keepBoth =>
        'Different photos come in under a numbered name.',
      ConflictPolicy.skip when moves => _for(
          count,
          'The photo with this name stays where it is.',
          'The photos with these names stay where they are.',
        ),
      ConflictPolicy.skip => _for(
          count,
          'The photo with this name is not copied.',
          'The photos with these names are not copied.',
        ),
    };
    return '${countOf(count, 'name')} ${_for(count, 'is', 'are')} already '
        'taken in $_destination. $what';
  }

  /// Mentions the photos that the new ones will join.
  String? get sortedBeforeNote {
    final plan = this.plan;
    if (plan == null || plan.isEmpty || onlyCompares) return null;
    if (plan.alreadySorted == 0) return null;
    return 'RAW and JPG already hold ${files(plan.alreadySorted)}.';
  }

  /// What the folder holds besides the photos and the edits that go with them.
  ({int count, String names})? get _others {
    final others = plan?.otherCount ?? 0;
    final leftEdits =
        state.includeSidecars || onlyEdits ? 0 : plan?.sidecarCount ?? 0;
    if (others + leftEdits == 0) return null;
    return (
      count: others + leftEdits,
      names: [
        if (others > 0) countOf(others, 'other file'),
        if (leftEdits > 0) edits(leftEdits),
      ].join(' and '),
    );
  }

  /// What a move leaves behind.
  String? get staying {
    final others = _others;
    if (others == null) return null;
    final verb =
        result != null ? 'stayed' : _for(others.count, 'stays', 'stay');
    return '${others.names} $verb here';
  }

  /// What the copies come without. Whoever wants to empty a memory card
  /// afterwards has to know.
  String? get notCopiedNote {
    final others = _others;
    if (others == null || moves || plan!.isEmpty) return null;
    final verb = result != null
        ? _for(others.count, 'was', 'were')
        : _for(others.count, 'is', 'are');
    return '${others.names} $verb not copied.';
  }

  // ---- After ----------------------------------------------------------------

  /// What the main button does after a sort that ended before its time.
  String get carryOnLabel {
    final verb = moves ? 'Move' : 'Copy';
    final left = result!.remaining;
    if (left == result!.total) return '$verb ${files(left)}';
    return left == 1 ? '$verb the last file' : '$verb the other ${files(left)}';
  }

  Words _report(SortResult result) {
    final done = result.moved ? 'moved' : 'copied';
    final count = result.photoCount;
    if (result.total == 0) return _reportOnEdits(result.sidecarCount);
    final String title;
    if (count == 0 && result.alreadyThere > 0 && _allWereThere(result)) {
      title = result.total == 1
          ? 'The photo was already there'
          : 'All ${files(result.total)} were already there';
    } else if (count == 0) {
      title = 'No photos were $done';
    } else if (count + result.alreadyThere < result.total) {
      title = '${formatCount(count)} of ${files(result.total)} $done';
    } else {
      title = '${files(count)} $done';
    }
    final folder = _quoted(input);
    return (
      title: title,
      detail: switch (result.moved) {
        _ when count == 0 => null,
        true => _for(
            count,
            'It is now in a subfolder of $folder.',
            'They are now in subfolders of $folder.',
          ),
        false => _for(
            count,
            'The original in $folder was left alone.',
            'The originals in $folder were left alone.',
          ),
      },
    );
  }

  /// After a sort in which only the edits of photos were left to move.
  static Words _reportOnEdits(int count) => (
        title: '${count == 0 ? 'No XMP edits were' : edits(count)} moved',
        detail: count == 0
            ? null
            : _for(
                count,
                'It is now next to its photo.',
                'They are now next to their photos.',
              ),
      );

  static bool _allWereThere(SortResult result) =>
      result.alreadyThere == result.total;

  /// Why the sort ended before its time, and what that leaves.
  String? get stoppedNote {
    final result = this.result;
    final reason = result?.stoppedReason;
    if (result == null || !result.cancelled && reason == null) return null;
    final left = result.remaining;
    return [
      reason == null ? 'You stopped the sort.' : _sentence(reason),
      if (left > 0)
        result.moved
            ? '${files(left)} ${_for(left, 'is', 'are')} still in '
                '${_quoted(input)}.'
            : '${files(left)} ${_for(left, 'was', 'were')} not copied yet.',
    ].join(' ');
  }

  /// Photos left out because a different photo has their name.
  String? get conflictNote {
    final result = this.result;
    if (result == null || result.conflicts.isEmpty) return null;
    final count = result.conflicts.length;
    final what = result.moved
        ? '${_for(count, 'is', 'are')} still in ${_quoted(input)}'
        : '${_for(count, 'was', 'were')} not copied';
    return '${files(count)} $what. '
        '${_for(count, 'A different photo already has its name', 'Different photos already have their names')} '
        'in $_destination.';
  }

  String? get failureNote {
    final count = failures.ofFiles.length;
    if (count == 0) return null;
    final what = state.phase == SortPhase.undone
        ? 'put back'
        : moves
            ? 'moved'
            : 'copied';
    return '${files(count)} could not be $what.';
  }

  String? get decisionsNote => failures.ofDecisions.isEmpty
      ? null
      : 'Some decisions to keep or skip may be missing.';

  String? get renamedNote {
    final count = result?.renamed ?? 0;
    if (count == 0) return null;
    return '${files(count)} got a numbered name, because a different photo '
        'already had ${_for(count, 'its', 'theirs')}.';
  }

  String? get editsNote {
    final count = result?.sidecarCount ?? 0;
    // Otherwise the headline says so.
    if (count == 0 || result!.total == 0) return null;
    return '${edits(count)} went along with '
        '${_for(count, 'its photo', 'their photos')}.';
  }

  /// Photos that were at the destination already, unless the headline says so.
  String? get alreadyThereNote {
    final result = this.result;
    if (result == null || _allWereThere(result)) return null;
    final count = result.alreadyThere;
    if (count == 0) return null;
    final were = _for(count, 'was', 'were');
    return result.moved
        ? '${files(count)} $were already in RAW or JPG. '
            '${_for(count, 'Its extra copy', 'Their extra copies')} stayed in '
            '${_quoted(input)}.'
        : '${files(count)} $were already in $_destination and '
            '$were not copied again.';
  }

  // ---- After taking it back -------------------------------------------------

  static String _undone(UndoResult undo) {
    final left = undo.failures.ofFiles.length;
    if (undo.restored == 0) return 'No files could be put back';
    if (left == 0) return 'Everything is back where it was';
    return '${formatCount(undo.restored)} of ${files(undo.restored + left)} '
        '${_for(undo.restored, 'is', 'are')} back where '
        '${_for(undo.restored, 'it was', 'they were')}';
  }
}

String _sentence(String text) =>
    RegExp(r'[.!?…]$').hasMatch(text) ? text : '$text.';

/// The first sentence as the title, the others as the detail.
Words _split(String message) {
  final end = message.indexOf('. ');
  return end < 0
      ? (title: message, detail: null)
      : (title: message.substring(0, end), detail: message.substring(end + 2));
}
