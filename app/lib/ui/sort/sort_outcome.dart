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

/// Why the last thing asked for did not work, unless [OutcomeWords] say so.
class ProblemBanner extends StatelessWidget {
  const ProblemBanner(this.status, {super.key, this.padding = EdgeInsets.zero});

  final SortStatus status;

  /// Around the banner, when there is one.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final message = status.state.message;
    return status.state.phase != SortPhase.error ||
            status.isUnreadable ||
            message == null
        ? const SizedBox.shrink()
        : Padding(
            padding: padding,
            child: MessageBanner(message: message, tone: MessageTone.problem),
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

/// The folder as it will be, or as it has become.
class OutcomeDrawing extends StatelessWidget {
  const OutcomeDrawing(this.status, {super.key, required this.sheetHeight});

  final SortStatus status;
  final double sheetHeight;

  @override
  Widget build(BuildContext context) {
    final plan = status.plan;
    if (status.result ?? status.earlier case final result?) {
      return _report(result);
    }
    // Nobody knows what is in it.
    if (status.isUnreadable) return const SizedBox.shrink();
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
        'RAW': _planned(plan.rawCount),
        'JPG': _planned(plan.jpgCount),
      },
      staying: status.moves ? status.staying : null,
      sheetHeight: sheetHeight,
    );
  }

  /// Which of the two subfolders the taken names are in only shows while
  /// sorting.
  FolderFill _planned(int count) => FolderFill.planned(
        count,
        arriving: status.onlyCompares
            ? Arriving.none
            : status.mayBeFewer
                ? Arriving.some
                : Arriving.all,
      );

  Widget _nothing(SortPlan plan) {
    final sorted = status.isSorted ? plan.alreadySorted : 0;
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

  Widget _report(SortResult result) {
    // A sort that dealt with what an earlier one left had fewer photos ahead of
    // it than the plan says.
    final plan = status.plan?.photoCount == result.total ? status.plan : null;

    int held(bool Function(String path) isKind) =>
        result.conflicts.where(isKind).length +
        result.failures.where((failure) => isKind(failure.path)).length;

    FolderFill fill(int arrived, int held, int? planned) {
      final total = math.max(planned ?? 0, arrived + held);
      // Once every photo has had its turn, those that neither arrived nor were
      // held up have been there all along.
      final there = result.isComplete ? total - held : arrived;
      return FolderFill.sorted(total, there: there, held: held);
    }

    return FolderDrawing(
      name: nameOf(status.output),
      subfolders: {
        'RAW': fill(result.rawCount, held(isRaw), plan?.rawCount),
        'JPG': fill(result.jpgCount, held(isJpg), plan?.jpgCount),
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
                onPressed: () => _bringInNumbered(ref),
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
                ? ref.read(sortControllerProvider.notifier).start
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

  /// Runs the sort again for the photos that were held up by their names.
  Future<void> _bringInNumbered(WidgetRef ref) async {
    final controller = ref.read(sortControllerProvider.notifier);
    final before = ref.read(sortControllerProvider).onConflict;
    controller.setOnConflict(ConflictPolicy.keepBoth);
    await controller.start();
    // Asked for these photos, not for every sort to come.
    controller.setOnConflict(before);
  }
}
