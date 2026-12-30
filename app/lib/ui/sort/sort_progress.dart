import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/sort_controller.dart';
import '../theme.dart';
import '../widgets/middle_ellipsis.dart';
import 'sort_words.dart';

/// How far a sort, or taking one back, has come.
///
/// The only part of the screen that follows the progress, which changes many
/// times a second.
class SortProgressView extends ConsumerStatefulWidget {
  const SortProgressView({super.key, this.onStop});

  /// Null when the work cannot be stopped.
  final VoidCallback? onStop;

  @override
  ConsumerState<SortProgressView> createState() => _SortProgressViewState();
}

class _SortProgressViewState extends ConsumerState<SortProgressView> {
  /// Stopping waits for the file being copied, which can take a while.
  bool _stopping = false;

  /// Stays while this view fades out, after the work is done.
  SortProgress? _progress;

  @override
  Widget build(BuildContext context) {
    final progress = _progress =
        ref.watch(sortControllerProvider.select((s) => s.progress)) ??
            _progress;
    // The current file is still being worked on.
    final share = progress == null || progress.total == 0
        ? null
        : (progress.current - 1) / progress.total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          progress == null
              ? 'Getting ready'
              : '${formatCount(progress.current)} of '
                  '${formatCount(progress.total)}',
          style: DataText.medium,
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: share,
          minHeight: 6,
          borderRadius: BorderRadius.circular(3),
          semanticsLabel: 'Progress',
        ),
        const SizedBox(height: 8),
        MiddleEllipsis(
          progress?.fileName ?? '',
          style: DataText.small,
        ),
        if (widget.onStop != null) ...[
          const SizedBox(height: 12),
          OutlinedButton(
            style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(64, 44)),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: _stopping
                ? null
                : () {
                    setState(() => _stopping = true);
                    widget.onStop!();
                  },
            child: Text(
              _stopping ? 'Stopping after this file' : 'Stop',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );
  }
}
