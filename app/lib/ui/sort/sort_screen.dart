import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/sort_controller.dart';
import '../theme.dart';
import '../widgets/folder_drop_target.dart';
import '../widgets/press_guard.dart';
import 'sort_actions.dart';
import 'sort_choices.dart';
import 'sort_invitation.dart';
import 'sort_outcome.dart';
import 'sort_status.dart';

/// Separates a folder into `RAW/` and `JPG/`, in three moments on one screen:
/// choose a folder, check what will happen to it, see what happened.
class SortScreen extends ConsumerStatefulWidget {
  const SortScreen({super.key, this.active = true});

  /// Whether this screen is in front (see [FolderDropTarget.enabled]).
  final bool active;

  @override
  ConsumerState<SortScreen> createState() => _SortScreenState();
}

class _SortScreenState extends ConsumerState<SortScreen> {
  /// Of the part that holds the outcome.
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Everything but the progress, which has a widget of its own.
    ref.watch(
      sortControllerProvider.select(
        (s) => (
          s.phase,
          s.inputPath,
          s.outputPath,
          s.plan,
          s.planning,
          s.result,
          s.undo,
          s.message,
          s.notice,
          s.includeSidecars,
          s.onConflict,
        ),
      ),
    );
    // News comes at the top, wherever the person scrolled to in the meantime.
    ref.listen(sortControllerProvider.select((s) => s.phase), (_, _) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });

    final controller = ref.read(sortControllerProvider.notifier);
    final state = ref.read(sortControllerProvider);
    final isWide = MediaQuery.sizeOf(context).width >= compactWidth;
    final Widget child;
    if (state.inputPath == null) {
      child = SortInvitation(
        problem: state.notice,
        onDismissProblem: controller.dismissNotice,
        onChoose: controller.pickInput,
      );
    } else {
      final status = SortStatus(state);
      child = isWide
          ? _WideLayout(status, scroll: _scroll)
          : _CompactLayout(status, scroll: _scroll);
    }

    return FolderDropTarget(
      message: 'Drop to sort this folder',
      enabled: widget.active && !state.busy,
      onFolder: controller.dropInput,
      child: PressGuard(
        purpose: (
          state.phase,
          state.inputPath,
          state.outputPath,
          state.result,
        ),
        child: child,
      ),
    );
  }
}

/// Choices on the left, what they lead to on the right.
class _WideLayout extends StatelessWidget {
  const _WideLayout(this.status, {required this.scroll});

  final SortStatus status;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: (size.width * 0.35).clamp(300, 400),
          child: Material(
            color: AppColors.panel,
            child: SafeArea(
              right: false,
              child: Padding(
                // Puts the folder's name on one line with the headline.
                padding: const EdgeInsets.fromLTRB(16, 32, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Header(status),
                    const SizedBox(height: 28),
                    Expanded(child: _panel(context)),
                  ],
                ),
              ),
            ),
          ),
        ),
        const VerticalDivider(),
        Expanded(
          child: SafeArea(
            left: false,
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: size.width < 1000 ? 24 : 40,
                    vertical: 28,
                  ),
                  sliver: SliverConstrainedCrossAxis(
                    maxExtent: 720,
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        SliverToBoxAdapter(child: OutcomeWords(status)),
                        UndoNotes(status),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          sliver: SliverToBoxAdapter(
                            child: OutcomeDrawing(
                              status,
                              // Fills a tall window and leaves room for notes.
                              sheetHeight:
                                  ((size.height - 560) / 2).clamp(56, 110),
                            ),
                          ),
                        ),
                        OutcomeNotes(status),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The choices, which turn into the next steps once the folder is sorted.
  Widget _panel(BuildContext context) {
    const beside = EdgeInsets.symmetric(horizontal: 8);
    const problemPadding = EdgeInsets.fromLTRB(8, 0, 8, 24);
    // On a phone held sideways, the progress leaves no room for the choices,
    // which are locked meanwhile anyway.
    final isAlone =
        status.state.busy && MediaQuery.sizeOf(context).height < lowHeight;
    // One fades out before the other fades in, or their texts would mix.
    const half = Interval(0.5, 1);
    return AnimatedSwitcher(
      duration: motionOf(context),
      switchInCurve: half,
      switchOutCurve: half,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: status.isSettled || isAlone
          ? SingleChildScrollView(
              key: ValueKey(isAlone ? 'busy' : 'settled'),
              child: Column(
                children: [
                  ProblemBanner(status, padding: problemPadding),
                  Padding(padding: beside, child: MainAction(status)),
                  if (!isAlone) ...[
                    const SizedBox(height: 12),
                    NextSteps(status),
                  ],
                ],
              ),
            )
          : Column(
              key: const ValueKey('choosing'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  // In a low window the last choice may be out of sight, which
                  // only a scrollbar that stays gives away.
                  child: ScrollbarTheme(
                    data: const ScrollbarThemeData(
                      thumbVisibility: WidgetStatePropertyAll(true),
                      thickness: WidgetStatePropertyAll(6),
                      crossAxisMargin: 0,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          ProblemBanner(status, padding: problemPadding),
                          SortChoices(status),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Padding(padding: beside, child: MainAction(status)),
              ],
            ),
    );
  }
}

/// Everything below each other, with the main action within reach of the
/// thumb.
class _CompactLayout extends StatelessWidget {
  const _CompactLayout(this.status, {required this.scroll});

  final SortStatus status;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(8, 20, 8, 0),
                  sliver: SliverToBoxAdapter(child: _Header(status)),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverToBoxAdapter(
                    child: ProblemBanner(
                      status,
                      padding: const EdgeInsets.only(top: 16),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  sliver: SliverToBoxAdapter(child: OutcomeWords(status)),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: UndoNotes(status),
                ),
                if (!status.isSettled)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(8, 24, 8, 0),
                    sliver: SliverToBoxAdapter(child: SortChoices(status)),
                  ),
                SliverPadding(
                  key: const ValueKey('drawing'),
                  padding: const EdgeInsets.fromLTRB(16, 28, 16, 28),
                  sliver: SliverToBoxAdapter(
                    child: OutcomeDrawing(status, sheetHeight: 48),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: OutcomeNotes(status),
                ),
                if (status.isSettled)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                    sliver: SliverToBoxAdapter(
                      child: NextSteps(status, withUndo: false),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          Container(
            color: AppColors.panel,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: MainAction(status, withUndo: true),
          ),
        ],
      ),
    );
  }
}

/// The chosen folder, with a way to change it as long as that means anything.
class _Header extends ConsumerWidget {
  const _Header(this.status);

  final SortStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: FolderHeader(
        path: status.input,
        onChange: status.state.busy || status.isSettled
            ? null
            : ref.read(sortControllerProvider.notifier).pickInput,
      ),
    );
  }
}
