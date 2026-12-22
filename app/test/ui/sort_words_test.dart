import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/sort_controller.dart';
import 'package:photo_sorter/ui/sort/sort_status.dart';
import 'package:photo_sorter/ui/sort/sort_words.dart';

import 'sort_support.dart';

void main() {
  /// Before a sort: [plan] for photos that go to [output], or stay in their
  /// folder when it is null.
  SortStatus ready(
    SortPlan plan, {
    String? output,
    ConflictPolicy onConflict = ConflictPolicy.skip,
    bool includeSidecars = true,
  }) =>
      SortStatus(
        SortUiState(
          inputPath: shoot,
          outputPath: output,
          plan: plan,
          onConflict: onConflict,
          includeSidecars: includeSidecars,
        ),
      );

  /// After a sort. Photos were moved unless they went to [backup].
  SortStatus after({
    SortPlan? plan,
    int raw = 0,
    int jpg = 0,
    int skipped = 0,
    int? total,
    bool copied = false,
    bool cancelled = false,
    int edits = 0,
    int renamed = 0,
    List<String> conflicts = const [],
    List<FileFailure> failures = const [],
    String? stoppedReason,
  }) =>
      SortStatus(
        SortUiState(
          phase: cancelled ? SortPhase.cancelled : SortPhase.done,
          inputPath: shoot,
          outputPath: copied ? backup : null,
          plan: plan,
          result: SortResult(
            rawCount: raw,
            jpgCount: jpg,
            skipped: skipped,
            moved: !copied,
            outputPath: copied ? backup : shoot,
            cancelled: cancelled,
            sidecarCount: edits,
            renamed: renamed,
            conflicts: conflicts,
            failures: failures,
            total: total ?? raw + jpg + skipped + failures.length,
            stoppedReason: stoppedReason,
          ),
        ),
      );

  test('counts have separators and the right plural', () {
    expect(files(0), '0 files');
    expect(files(1), '1 file');
    expect(files(12408), '12,408 files');
  });

  test('sizes read like the label of a drive', () {
    const sizes = {
      0: '0 bytes',
      1: '1 byte',
      999: '999 bytes',
      1000: '1 KB',
      45678: '46 KB',
      63800000: '63.8 MB',
      142900000: '143 MB',
      999940000: '1.0 GB',
      14380000000: '14.4 GB',
      2000000000000: '2.0 TB',
    };
    for (final MapEntry(key: bytes, value: label) in sizes.entries) {
      expect(formatBytes(bytes), label);
    }
  });

  group('Before sorting', () {
    test('moving and copying are told apart everywhere', () {
      const plan = SortPlan(rawCount: 405, jpgCount: 405);
      final moving = ready(plan);
      expect(moving.actionLabel, 'Move 810 files');
      expect(moving.headline, (
        title: '810 files will be moved',
        detail: 'The photos go into subfolders of “Coast and forest”.',
      ));

      final copying = ready(plan, output: backup);
      expect(copying.actionLabel, 'Copy 810 files');
      expect(copying.headline, (
        title: '810 files will be copied',
        detail: '“Coast and forest” stays as it is.',
      ));
    });

    test('a single photo is not many', () {
      const plan = SortPlan(rawCount: 1, sidecarCount: 1, otherCount: 1);
      expect(ready(plan).actionLabel, 'Move 1 file');
      expect(ready(plan).headline, (
        title: '1 file will be moved',
        detail: 'The photo goes into a subfolder of “Coast and forest”.',
      ));
      expect(ready(plan).staying, '1 other file stays here');
      expect(
        ready(plan, includeSidecars: false).staying,
        '1 other file and 1 XMP edit stay here',
      );
    });

    test('whatever will be missing from the copies is mentioned', () {
      const plan = SortPlan(rawCount: 44, sidecarCount: 2, otherCount: 1);
      expect(
        ready(plan, output: backup).notCopiedNote,
        '1 other file is not copied.',
      );
      expect(
        ready(plan, output: backup, includeSidecars: false).notCopiedNote,
        '1 other file and 2 XMP edits are not copied.',
      );
      expect(ready(plan).notCopiedNote, isNull);
    });

    test('with taken names the number is an upper limit', () {
      const plan = SortPlan(rawCount: 44, jpgCount: 42, nameClashes: 10);
      final leaving = ready(plan);
      expect(leaving.actionLabel, 'Move up to 76 files');
      expect(leaving.headline.title, 'Up to 76 of 86 files will be moved');
      expect(
        leaving.clashNote,
        '10 names are already taken in RAW and JPG. The photos with these '
        'names stay where they are.',
      );
      expect(
        ready(plan, output: backup).clashNote,
        '10 names are already taken in “Photos”. The photos with these names '
        'are not copied.',
      );
      expect(
        ready(const SortPlan(rawCount: 44, nameClashes: 1)).clashNote,
        '1 name is already taken in RAW and JPG. The photo with this name '
        'stays where it is.',
      );

      final numbering =
          ready(plan, output: backup, onConflict: ConflictPolicy.keepBoth);
      expect(numbering.actionLabel, 'Copy up to 86 files');
      expect(numbering.headline.title, 'Up to 86 files will be copied');
      expect(
        numbering.clashNote,
        '10 names are already taken in “Photos”. Different photos come in '
        'under a numbered name.',
      );
    });

    test('with every name taken, all there is to do is to compare', () {
      const plan = SortPlan(rawCount: 2, jpgCount: 1, nameClashes: 3);
      final status = ready(plan, output: backup);
      expect(status.actionLabel, 'Compare 3 files');
      expect(status.headline, (
        title: 'No photos will be copied',
        detail: 'All 3 names are already taken in “Photos”. Compare the photos '
            'to see which of them are really there.',
      ));
      expect(status.clashNote, isNull);
      expect(
        ready(plan, onConflict: ConflictPolicy.keepBoth).actionLabel,
        'Move up to 3 files',
      );
    });

    test('photos sorted before are mentioned', () {
      const plan = SortPlan(rawCount: 3, alreadySorted: 1);
      expect(ready(plan).sortedBeforeNote, 'RAW and JPG already hold 1 file.');
      expect(ready(const SortPlan(rawCount: 3)).sortedBeforeNote, isNull);
    });

    test('an empty folder is not the same as a sorted one', () {
      expect(
        ready(const SortPlan(alreadySorted: 1)).headline,
        (
          title: 'Everything here is sorted',
          detail: '1 file is already in RAW and JPG.',
        ),
      );
      expect(
        ready(const SortPlan()).headline.title,
        'No photos directly in this folder',
      );
      // Edits that were left behind are not sorted, though their photos are.
      final onlyEdits =
          ready(const SortPlan(alreadySorted: 86, sidecarCount: 2));
      expect(onlyEdits.headline, (
        title: '2 XMP edits are left to sort',
        detail: 'The photos are already sorted. The edits go next to them.',
      ));
      expect(onlyEdits.actionLabel, 'Move 2 XMP edits');
      // Photos at the destination say nothing about the folder itself.
      expect(
        ready(const SortPlan(alreadySorted: 9), output: backup).headline.title,
        'No photos directly in this folder',
      );
    });
  });

  group('After sorting', () {
    test('says how many made it', () {
      expect(after(raw: 44, jpg: 42).headline, (
        title: '86 files moved',
        detail: 'They are now in subfolders of “Coast and forest”.',
      ));
      expect(after(raw: 1).headline, (
        title: '1 file moved',
        detail: 'It is now in a subfolder of “Coast and forest”.',
      ));
      expect(
        after(raw: 40, jpg: 35, total: 86, copied: true, cancelled: true)
            .headline,
        (
          title: '75 of 86 files copied',
          detail: 'The originals in “Coast and forest” were left alone.',
        ),
      );
      expect(
        after(jpg: 1, copied: true).headline.detail,
        'The original in “Coast and forest” was left alone.',
      );
      // None is missing when the others were there before.
      expect(
        after(raw: 40, jpg: 35, skipped: 11).headline.title,
        '75 files moved',
      );
      expect(
        after(raw: 40, jpg: 35, skipped: 11, conflicts: [raw(0)])
            .headline
            .title,
        '75 of 86 files moved',
      );
    });

    test('says what came along', () {
      expect(
        after(raw: 9, edits: 2).editsNote,
        '2 XMP edits went along with their photos.',
      );
      expect(
        after(raw: 9, edits: 1).editsNote,
        '1 XMP edit went along with its photo.',
      );
      expect(after(raw: 9).editsNote, isNull);
    });

    test('whatever is missing from the copies is mentioned', () {
      const plan = SortPlan(rawCount: 86, otherCount: 2);
      expect(
        after(plan: plan, raw: 86, copied: true).notCopiedNote,
        '2 other files were not copied.',
      );
      expect(after(plan: plan, raw: 86).notCopiedNote, isNull);
    });

    test('nothing to do is different from nothing done', () {
      expect(
        after(skipped: 86).headline.title,
        'All 86 files were already there',
      );
      expect(after(skipped: 1).headline.title, 'The photo was already there');
      expect(after(skipped: 86).alreadyThereNote, isNull);
      expect(
        after(
          skipped: 2,
          conflicts: [raw(0), raw(1)],
          copied: true,
        ).headline,
        (title: 'No photos were copied', detail: null),
      );
    });

    test('a photo that was there is not a photo in the way', () {
      final moved = after(raw: 7, skipped: 3, conflicts: [raw(0)]);
      expect(
        moved.alreadyThereNote,
        '2 files were already in RAW or JPG. Their extra copies stayed in '
        '“Coast and forest”.',
      );
      expect(
        moved.conflictNote,
        '1 file is still in “Coast and forest”. A different photo already has '
        'its name in RAW and JPG.',
      );

      final copied =
          after(raw: 7, skipped: 3, conflicts: [raw(0), jpg(0)], copied: true);
      expect(
        copied.alreadyThereNote,
        '1 file was already in “Photos” and was not copied again.',
      );
      expect(
        copied.conflictNote,
        '2 files were not copied. Different photos already have their names '
        'in “Photos”.',
      );
    });

    test('says why it ended early and what is left', () {
      final stopped = after(raw: 12, jpg: 11, total: 86, cancelled: true);
      expect(
        stopped.stoppedNote,
        'You stopped the sort. 63 files are still in “Coast and forest”.',
      );
      expect(stopped.carryOnLabel, 'Move the other 63 files');
      expect(
        after(total: 86, cancelled: true).carryOnLabel,
        'Move 86 files',
      );
      expect(
        after(raw: 9, total: 10, cancelled: true).carryOnLabel,
        'Move the last file',
      );

      // The photo that failed is among those that are left.
      final full = after(
        raw: 20,
        total: 86,
        copied: true,
        failures: [FileFailure(path: raw(20), reason: 'The disk is full')],
        stoppedReason: 'The disk is full',
      );
      expect(
        full.stoppedNote,
        'The disk is full. 66 files were not copied yet.',
      );
      expect(full.carryOnLabel, 'Copy the other 66 files');
      expect(after(raw: 86).stoppedNote, isNull);
    });

    test('an edit that failed does not count as a photo', () {
      final status = after(
        raw: 2,
        total: 2,
        failures: [
          const FileFailure(path: '$shoot/DSC04207.xmp', reason: 'In use'),
        ],
      );
      expect(status.result!.isComplete, isTrue);
      expect(status.stoppedNote, isNull);
      expect(status.failureNote, '1 file could not be moved.');
    });

    test('trouble with the decisions does not count as a photo or a file', () {
      final status = after(
        raw: 1,
        total: 2,
        cancelled: true,
        failures: [lostDecisions],
      );
      expect(status.result!.isComplete, isFalse);
      expect(status.carryOnLabel, 'Move the last file');
      expect(status.failureNote, isNull);
    });
  });

  test('taking a sort back counts what returned', () {
    String title(UndoResult undo) => SortStatus(
          SortUiState(
            phase: SortPhase.undone,
            inputPath: shoot,
            undo: undo,
          ),
        ).headline.title;
    const failure = FileFailure(path: '$shoot/RAW/DSC04207.ARW', reason: '');
    expect(
      title(const UndoResult(restored: 88)),
      'Everything is back where it was',
    );
    expect(
      title(const UndoResult(restored: 1, failures: [failure])),
      '1 of 2 files is back where it was',
    );
    expect(
      title(const UndoResult(restored: 86, failures: [failure, failure])),
      '86 of 88 files are back where they were',
    );
    expect(
      title(const UndoResult(restored: 0, failures: [failure])),
      'No files could be put back',
    );
    expect(
      title(const UndoResult(restored: 88, failures: [lostDecisions])),
      'Everything is back where it was',
    );
  });
}
