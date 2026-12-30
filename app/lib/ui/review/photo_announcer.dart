import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../counts.dart';

/// Has a screen reader say what was decided and which photo is shown now.
///
/// By itself it only tells about what has the keyboard focus, and with keys
/// that stays where it is.
class PhotoAnnouncer extends ConsumerStatefulWidget {
  const PhotoAnnouncer({super.key, required this.active, required this.child});

  /// False while the other tab of the app is shown.
  final bool active;

  final Widget child;

  @override
  ConsumerState<PhotoAnnouncer> createState() => _PhotoAnnouncerState();
}

class _PhotoAnnouncerState extends ConsumerState<PhotoAnnouncer> {
  // What has happened since the last announcement.
  String? _decision;
  bool _hasMoved = false;
  Timer? _pause;

  /// The last announcement, where it has to stand on the screen to be read.
  String _written = '';

  @override
  void initState() {
    super.initState();
    ref.listenManual(cullControllerProvider, _onChange);
  }

  @override
  void didUpdateWidget(PhotoAnnouncer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // It would be read again when this screen comes back.
    if (!widget.active) _written = '';
  }

  @override
  void dispose() {
    _pause?.cancel();
    super.dispose();
  }

  void _onChange(CullState? before, CullState now) {
    final photo = now.currentPair;
    if (before == null || photo == null) return;
    final hasMoved = before.currentPair?.id != photo.id ||
        before.dir?.path != now.dir?.path;
    final flag = now.flagOf(photo);
    final isDecided =
        identical(before.pairs, now.pairs) && before.flagOf(photo) != flag;
    if (!hasMoved && !isDecided) return;

    _hasMoved |= hasMoved;
    if (isDecided) {
      _decision = switch (flag) {
        // Only undo goes to a photo and changes its decision in one.
        _ when hasMoved => 'Undone.',
        CullFlag.keep => 'Kept.',
        CullFlag.skip => 'Skipped.',
        CullFlag.undecided => 'Decision cleared.',
      };
    }
    // The next photo comes a moment after the decision, and many go by while
    // an arrow key is held.
    _pause?.cancel();
    _pause = Timer(advanceDelay * 2, _announce);
  }

  void _announce() {
    final review = ref.read(cullControllerProvider);
    final photo = review.currentPair;
    final words = [
      ?_decision,
      if (_hasMoved && photo != null)
        [
          photo.id,
          '${formatCount(review.index + 1)} of '
              '${formatCount(review.pairs.length)}',
          ...switch (review.flagOf(photo)) {
            CullFlag.keep => const ['already kept'],
            CullFlag.skip => const ['already skipped'],
            CullFlag.undecided => const [],
          },
        ].join(', '),
    ].join(' ');
    _decision = null;
    _hasMoved = false;
    if (!widget.active || !SemanticsBinding.instance.semanticsEnabled) return;

    if (MediaQuery.supportsAnnounceOf(context)) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          words,
          Directionality.of(context),
        ),
      );
    } else {
      setState(() => _written = words);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          // Android takes no announcements, but reads a live region when its
          // text changes. The systems for computers never do that.
          if (_written.isNotEmpty)
            Positioned(
              left: 0,
              top: 0,
              width: 1,
              height: 1,
              child: Semantics(
                container: true,
                liveRegion: true,
                // Not one more thing to come across between the others.
                accessibilityFocusBlockType:
                    AccessibilityFocusBlockType.blockNode,
                label: _written,
              ),
            ),
        ],
      );
}
