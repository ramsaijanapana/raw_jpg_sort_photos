import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../counts.dart';
import '../theme.dart';
import 'decision_look.dart';

/// The whole shoot on one strip, from the first photo to the last.
///
/// Kept photos rise above the line and skipped ones hang below it, the way the
/// arrow keys decide. What is still to decide stays on the line. Each decision
/// has a side of its own, so that even with many photos to a pixel a single
/// one always shows.
class ShootMap extends StatelessWidget {
  const ShootMap({super.key, required this.compact});

  /// Makes the strip easier to hit with a finger.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16),
      child: Row(
        children: [
          // The marker says the same.
          const ExcludeSemantics(child: _Position()),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _Strip(margin: compact ? 10 : 4),
            ),
          ),
        ],
      ),
    );
  }
}

/// `12 / 44`
class _Position extends ConsumerWidget {
  const _Position();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(cullControllerProvider.select((s) => s.index));
    final total =
        ref.watch(cullControllerProvider.select((s) => s.pairs.length));
    final count = formatCount(total);
    return Stack(
      children: [
        // Reserves the width of the last number, so that the strip next to it
        // stays where it is.
        Visibility.maintain(
          visible: false,
          child: Text('$count / $count', style: DataText.small),
        ),
        Text('${formatCount(index + 1)} / $count', style: DataText.small),
      ],
    );
  }
}

class _Strip extends ConsumerWidget {
  const _Strip({required this.margin});

  /// Room above and below the strip that still reacts to the pointer.
  final double margin;

  static const _height = 24.0;

  /// Keeps a photo a sliver when there are only a few of them.
  static const _maxPhotoWidth = 32.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total =
        ref.watch(cullControllerProvider.select((s) => s.pairs.length));

    void goTo(Offset position) {
      final controller = ref.read(cullControllerProvider.notifier);
      final state = ref.read(cullControllerProvider);
      final index = (position.dx / context.size!.width * total)
          .floor()
          .clamp(0, total - 1);
      final target = nearestVisible(state, index);
      if (target == null) {
        // The filter hides every photo there is to go to.
        controller
          ..setFilter(CullFilter.all)
          ..goto(index);
      } else if (target != state.index) {
        controller.goto(target);
      }
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // A screen reader moves the marker instead. To drag without a pointer
        // would lead to the first photo.
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragDown: (details) => goTo(details.localPosition),
        onHorizontalDragUpdate: (details) => goTo(details.localPosition),
        child: Container(
          height: _height + 2 * margin,
          padding: EdgeInsets.symmetric(vertical: margin),
          constraints: BoxConstraints(maxWidth: total * _maxPhotoWidth),
          child: const Stack(
            fit: StackFit.expand,
            children: [_Decisions(), _Marker()],
          ),
        ),
      ),
    );
  }
}

/// The photo closest to [index] that passes the filter.
int? nearestVisible(CullState state, int index) {
  if (state.matchesFilter(state.pairs[index])) return index;
  final after = state.nextVisible(index);
  final before = state.nextVisible(index, forward: false);
  if (after == null || before == null) return after ?? before;
  return after - index < index - before ? after : before;
}

/// Repainted for a decision or another filter, but not for every step.
class _Decisions extends ConsumerWidget {
  const _Decisions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (pairs, flags, filter) = ref.watch(
      cullControllerProvider.select((s) => (s.pairs, s.flags, s.filter)),
    );
    return RepaintBoundary(
      child: CustomPaint(painter: _DecisionsPainter(pairs, flags, filter)),
    );
  }
}

class _DecisionsPainter extends CustomPainter {
  _DecisionsPainter(this.pairs, this.flags, this.filter);

  final List<PhotoPair> pairs;
  final Map<String, CullFlag> flags;
  final CullFilter filter;

  @override
  void paint(Canvas canvas, Size size) {
    if (pairs.isEmpty) return;
    final slot = size.width / pairs.length;
    // Photos are told apart by a gap for as long as there is room for one.
    final gap = slot >= 4 ? math.min(2.0, slot / 5) : 0.0;
    final middle = size.height / 2;

    final sides = {
      CullFlag.keep: Path(),
      CullFlag.undecided: Path(),
      CullFlag.skip: Path(),
    };
    void add(CullFlag flag, int from, int to) {
      final (top, bottom) = switch (flag) {
        CullFlag.keep => (3.0, middle - 2),
        CullFlag.undecided => (middle - 1, middle + 1),
        CullFlag.skip => (middle + 2, size.height - 3),
      };
      final left = from * slot + gap / 2;
      final right = math.max(to * slot - gap / 2, left + 2);
      sides[flag]!.addRect(Rect.fromLTRB(left, top, right, bottom));
    }

    CullFlag flagAt(int i) => flags[pairs[i].id] ?? CullFlag.undecided;
    var start = 0;
    for (var i = 1; i <= pairs.length; i++) {
      final runEnds =
          gap > 0 || i == pairs.length || flagAt(i) != flagAt(start);
      if (!runEnds) continue;
      add(flagAt(start), start, i);
      start = i;
    }

    final shown = sides[switch (filter) {
      CullFilter.all => null,
      CullFilter.undecided => CullFlag.undecided,
      CullFilter.keep => CullFlag.keep,
      CullFilter.skip => CullFlag.skip,
    }];
    // With nothing left to set apart, dimming all of it would only hide how
    // the shoot turned out.
    final dims = shown != null && !shown.getBounds().isEmpty;
    for (final MapEntry(key: flag, value: path) in sides.entries) {
      canvas.drawPath(
        path,
        Paint()
          ..color =
              flag.color.withValues(alpha: dims && path != shown ? 0.3 : 1),
      );
    }
  }

  @override
  bool shouldRepaint(_DecisionsPainter old) =>
      old.pairs != pairs || old.flags != flags || old.filter != filter;
}

/// Marks where in the shoot the current photo is.
class _Marker extends ConsumerWidget {
  const _Marker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (index, total) = ref.watch(
      cullControllerProvider.select((s) => (s.index, s.pairs.length)),
    );
    final controller = ref.read(cullControllerProvider.notifier);
    String position(int index) =>
        'Photo ${formatCount(index.clamp(0, total - 1) + 1)} of '
        '${formatCount(total)}';
    return Semantics(
      slider: true,
      label: 'Position in the shoot',
      value: position(index),
      increasedValue: position(index + 1),
      decreasedValue: position(index - 1),
      onIncrease: () => controller.nav(1),
      onDecrease: () => controller.nav(-1),
      child: RepaintBoundary(
        child: CustomPaint(painter: _MarkerPainter(index, total)),
      ),
    );
  }
}

class _MarkerPainter extends CustomPainter {
  _MarkerPainter(this.index, this.total);

  final int index;
  final int total;

  @override
  void paint(Canvas canvas, Size size) {
    if (total == 0) return;
    final slot = size.width / total;
    final width = math.max(slot, 6.0);
    final last = math.max(0.0, size.width - width);
    final left = ((index + 0.5) * slot - width / 2).clamp(0.0, last);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 0, width, size.height).deflate(1),
        const Radius.circular(2),
      ),
      Paint()
        ..color = AppColors.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_MarkerPainter old) =>
      old.index != index || old.total != total;
}
