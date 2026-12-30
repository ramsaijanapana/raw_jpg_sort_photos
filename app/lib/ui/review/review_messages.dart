import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/cull_controller.dart';
import '../counts.dart';
import '../theme.dart';
import '../widgets/message_banner.dart';
import 'top_bar.dart';

/// Shows only the kept photos, beginning with the first.
void lookThroughKept(CullController controller) => controller
  ..setFilter(CullFilter.keep)
  ..first();

/// What the person has to know right now, above the photos. Scrolls when it is
/// more than there is room for.
class ReviewMessages extends ConsumerStatefulWidget {
  const ReviewMessages({
    super.key,
    required this.compact,
    required this.warning,
    required this.onDismissWarning,
  });

  final bool compact;

  /// Why the folder that was just picked or dropped can't be used.
  final String? warning;
  final VoidCallback onDismissWarning;

  @override
  ConsumerState<ReviewMessages> createState() => _ReviewMessagesState();
}

class _ReviewMessagesState extends ConsumerState<ReviewMessages> {
  final _scroll = ScrollController();

  /// Whether the news that everything is decided was closed.
  bool _doneDismissed = false;

  @override
  void initState() {
    super.initState();
    // It is news again for another folder, and once there was something left
    // to decide.
    ref.listenManual(
      cullControllerProvider.select((s) => (s.pairs, s.undecidedCount > 0)),
      (_, _) {
        if (_doneDismissed) setState(() => _doneDismissed = false);
      },
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(cullControllerProvider.notifier);
    final (:saveFailed, :error, :notice, :done, :total, :kept) = ref.watch(
      cullControllerProvider.select(
        (s) => (
          saveFailed: s.saveFailed,
          error: s.error,
          notice: s.notice,
          done: s.filter == CullFilter.all &&
              s.pairs.isNotEmpty &&
              s.undecidedCount == 0,
          total: s.pairs.length,
          kept: s.keptCount > 0,
        ),
      ),
    );
    final messages = [
      if (saveFailed)
        MessageBanner(
          tone: MessageTone.problem,
          message: 'Your decisions can’t be saved in this folder. It may be '
              'locked, full or disconnected. Export the kept photos before you '
              'leave it.',
          action: TextButton(
            onPressed: controller.finishSaving,
            child: const Text('Try again'),
          ),
        ),
      if (error != null)
        MessageBanner(
          tone: MessageTone.problem,
          message: error,
          onDismiss: controller.dismissNotice,
        ),
      if (widget.warning case final warning?)
        MessageBanner(
          tone: MessageTone.attention,
          message: warning,
          onDismiss: widget.onDismissWarning,
        ),
      if (notice != null)
        MessageBanner(
          tone: MessageTone.attention,
          message: notice,
          onDismiss: controller.dismissNotice,
        ),
      if (done && !_doneDismissed)
        MessageBanner(
          message: total == 1
              ? 'The only photo is decided.'
              : 'All ${formatCount(total)} photos are decided.',
          // On a phone there is no room for it beside the message, and the
          // filter is right above.
          action: kept && !widget.compact
              ? TextButton(
                  onPressed: () => lookThroughKept(controller),
                  child: const Text('Look through the kept ones'),
                )
              : null,
          onDismiss: () => setState(() => _doneDismissed = true),
        ),
    ];
    if (messages.isEmpty) return const SizedBox.shrink();
    return Scrollbar(
      controller: _scroll,
      // A message further down would otherwise go unnoticed.
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.all(8),
        child: Column(spacing: 8, children: messages),
      ),
    );
  }
}

/// Takes the place of the photos when none passes the filter. For the filter
/// on undecided photos that means the work is done.
class NothingToShow extends ConsumerWidget {
  const NothingToShow({super.key, required this.onExport});

  final VoidCallback onExport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(cullControllerProvider.notifier);
    final (:filter, :kept, :skipped) = ref.watch(
      cullControllerProvider.select(
        (s) => (filter: s.filter, kept: s.keptCount, skipped: s.skipCount),
      ),
    );
    final done = filter == CullFilter.undecided;
    final (title, explanation) = switch (filter) {
      CullFilter.keep => (
          'No kept photos yet',
          'Photos you keep show up here.',
        ),
      CullFilter.skip => (
          'No skipped photos',
          'Photos you skip show up here. They stay in the folder.',
        ),
      _ => (
          'Every photo is decided',
          kept == 0
              ? 'You skipped all of them.'
              : '${formatCount(kept)} kept, ${formatCount(skipped)} skipped.',
        ),
    };
    final text = Theme.of(context).textTheme;
    return ColoredBox(
      color: AppColors.stage,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Semantics(
            liveRegion: true,
            container: true,
            child: Column(
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: text.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  explanation,
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: AppColors.inkMuted),
                ),
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (done && kept > 0) ...[
                      ExportButton(onPressed: onExport),
                      OutlinedButton(
                        onPressed: () => lookThroughKept(controller),
                        child: const Text('Look through the kept ones'),
                      ),
                    ] else
                      OutlinedButton(
                        onPressed: () => controller.setFilter(CullFilter.all),
                        child: const Text('Show all photos'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
