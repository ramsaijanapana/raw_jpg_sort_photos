import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/models.dart';
import '../../state/sort_controller.dart';
import '../theme.dart';
import '../widgets/message_banner.dart';
import 'folder_drawing.dart';
import 'sort_report.dart';
import 'sort_status.dart';
import 'sort_words.dart';

/// Why the last thing the person asked for did not work.
class ProblemBanner extends ConsumerWidget {
  const ProblemBanner(this.status, {super.key, this.padding = EdgeInsets.zero});

  final SortStatus status;

  /// Around the banner, when there is one.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = status.state.notice;
    if (notice == null) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: MessageBanner(
        message: notice,
        tone: MessageTone.problem,
        onDismiss: ref.read(sortControllerProvider.notifier).dismissNotice,
      ),
    );
  }
}

/// What will happen to the folder, is happening or has happened, in a line or
/// two.
class OutcomeWords extends ConsumerWidget {
  const OutcomeWords(this.status, {super.key});

  final SortStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final (:title, :detail) = status.headline;
    final hasNothing = status.plan?.isEmpty ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: true,
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.headlineMedium),
              if (detail != null) ...[
                const SizedBox(height: 6),
                Text(
                  detail,
                  style: text.bodyMedium?.copyWith(color: AppColors.inkMuted),
                ),
              ],
            ],
          ),
        ),
        if (hasNothing && !status.isSettled) ...[
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: ref.read(sortControllerProvider.notifier).pickInput,
            child: const Text('Choose another folder'),
          ),
        ],
      ],
    );
  }
}

/// The folder as it will be, as it fills or empties, or as it has become.
class OutcomeDrawing extends ConsumerWidget {
  const OutcomeDrawing(this.status, {super.key, required this.sheetHeight});

  final SortStatus status;
  final double sheetHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = status.plan;
    // Null as well before the first file has had its turn.
    final done = ref.watch(
      sortControllerProvider.select(
        (sort) => switch (sort.progress) {
          final now? => (raws: now.rawsDone, jpgs: now.jpgsDone),
          null => null,
        },
      ),
    );
    if (status.result case final result?) return _report(result, done);
    // Nobody knows what is in it.
    if (status.isUnusable) return const SizedBox.shrink();
    if (plan == null) {
      return FolderDrawing(
        name: nameOf(status.output),
        subfolders: const {'RAW': null, 'JPG': null},
        sheetHeight: sheetHeight,
      );
    }
    if (plan.isEmpty) return _nothing(plan);
    return FolderDrawing(
      name: nameOf(status.output),
      size: formatBytes(plan.totalBytes),
      subfolders: {
        'RAW': _planned(plan.rawCount, done?.raws),
        'JPG': _planned(plan.jpgCount, done?.jpgs),
      },
      staying: status.moves ? status.staying : null,
      sheetHeight: sheetHeight,
    );
  }

  /// Which of the two subfolders the taken names are in only shows while
  /// sorting.
  FolderFill _planned(int count, int? done) => done != null
      // More can have come in since the plan was made.
      ? FolderFill.sorted(math.max(count, done), there: done)
      : FolderFill.planned(
          count,
          arriving: status.onlyCompares
              ? Arriving.none
              : status.mayBeFewer
                  ? Arriving.some
                  : Arriving.all,
        );

  Widget _nothing(SortPlan plan) {
    final sorted = status.moves ? plan.alreadySorted : 0;
    return FolderDrawing(
      name: nameOf(status.input),
      subfolders: {
        if (sorted > 0) 'RAW and JPG': FolderFill.sorted(sorted, there: sorted),
      },
      staying: plan.otherCount > 0
          ? countOf(plan.otherCount, 'other file')
          : sorted > 0
              ? null
              : 'No files',
      sheetHeight: sheetHeight,
    );
  }

  /// What the [result] has made of the folder, and what is [done] since while
  /// a sort carries on with the rest or is taken back.
  Widget _report(SortResult result, ({int raws, int jpgs})? done) {
    // Photos can have come or gone since the plan was made.
    final plan = status.plan?.photoCount == result.total ? status.plan : null;
    // Only edits were left to move.
    if (result.total == 0 && plan != null) return _nothing(plan);

    int held(bool Function(String path) isKind) =>
        result.conflicts.where(isKind).length +
        result.failures.where((failure) => isKind(failure.path)).length;

    FolderFill fill(int arrived, int held, int? planned, int? done) {
      final total = math.max(planned ?? 0, arrived + held);
      // Once every photo has had its turn, those that neither arrived nor were
      // held up have been there all along.
      var there = result.isComplete ? total - held : arrived;
      if (done != null) {
        there = status.state.phase == SortPhase.undoing
            ? there - done
            // A copy begins with the first photo again, and finds it there.
            : status.moves
                ? there + done
                : math.max(there, done);
        there = there.clamp(0, total);
      }
      return FolderFill.sorted(
        total,
        there: there,
        held: math.min(held, total - there),
      );
    }

    return FolderDrawing(
      name: nameOf(status.output),
      subfolders: {
        'RAW': fill(
          result.rawCount,
          held(isRaw),
          plan?.rawCount,
          done?.raws,
        ),
        'JPG': fill(
          result.jpgCount,
          held(isJpg),
          plan?.jpgCount,
          done?.jpgs,
        ),
      },
      staying: plan != null && result.moved ? status.staying : null,
      sheetHeight: sheetHeight,
    );
  }
}

/// What an undo could not put back, right after the words that count the rest.
class UndoNotes extends StatelessWidget {
  const UndoNotes(this.status, {super.key});

  final SortStatus status;

  @override
  Widget build(BuildContext context) {
    if (status.state.phase != SortPhase.undone || status.failures.isEmpty) {
      return const SliverToBoxAdapter();
    }
    return SliverPadding(
      padding: const EdgeInsets.only(top: 24),
      sliver: _FailureNotes(status),
    );
  }
}

/// What went wrong with single files, and why.
class _FailureNotes extends StatelessWidget {
  const _FailureNotes(this.status, {this.onRetry});

  final SortStatus status;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return SliverMainAxisGroup(
      slivers: [
        if (status.failureNote case final message?)
          SliverNote(
            key: const ValueKey('files'),
            message: message,
            tone: MessageTone.attention,
            files: status.failures.ofFiles,
            action: onRetry == null
                ? null
                : OutlinedButton(
                    onPressed: onRetry,
                    child: const Text('Try again'),
                  ),
          ),
        if (status.decisionsNote case final message?)
          SliverNote(
            key: const ValueKey('decisions'),
            message: message,
            tone: MessageTone.attention,
            files: status.failures.ofDecisions,
          ),
      ],
    );
  }
}

/// Whatever the words and the drawing cannot say: what is in the way, what
/// went wrong, and what can be done about it.
class OutcomeNotes extends ConsumerWidget {
  const OutcomeNotes(this.status, {super.key});

  final SortStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = status.result;
    return SliverMainAxisGroup(
      slivers: [
        if (result == null) ...[
          if (status.clashNote case final message?)
            SliverNote(message: message, tone: MessageTone.attention),
          if (status.sortedBeforeNote case final message?)
            SliverNote(message: message),
          if (status.notCopiedNote case final message?)
            SliverNote(message: message),
        ] else if (!status.state.busy) ...[
          if (status.stoppedNote case final message?)
            SliverNote(
              message: message,
              // Nobody has to be alarmed about having pressed Stop.
              tone: result.stoppedReason == null
                  ? MessageTone.info
                  : MessageTone.attention,
            ),
          if (status.conflictNote case final message?)
            SliverNote(
              key: const ValueKey('conflicts'),
              message: message,
              tone: MessageTone.attention,
              files: [
                for (final path in result.conflicts)
                  FileFailure(path: path, reason: ''),
              ],
              action: OutlinedButton(
                // For these photos, not for every sort to come.
                onPressed: () => ref
                    .read(sortControllerProvider.notifier)
                    .start(onConflict: ConflictPolicy.keepBoth),
                child: Text(
                  result.conflicts.length == 1
                      ? 'Bring it in under a numbered name'
                      : 'Bring them in under numbered names',
                ),
              ),
            ),
          _FailureNotes(
            status,
            // Otherwise the main button does that, with all that is left.
            onRetry: result.isComplete
                ? () => ref
                    .read(sortControllerProvider.notifier)
                    .start(includeSidecars: result.total == 0 ? true : null)
                : null,
          ),
          if (status.renamedNote case final message?)
            SliverNote(message: message),
          if (status.alreadyThereNote case final message?)
            SliverNote(message: message),
          if (status.editsNote case final message?)
            SliverNote(message: message),
          if (status.notCopiedNote case final message?)
            SliverNote(message: message),
        ],
      ],
    );
  }
}
