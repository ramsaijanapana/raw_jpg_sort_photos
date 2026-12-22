import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/middle_ellipsis.dart';
import 'sort_words.dart';

/// How many of the photos meant for a subfolder will go there.
enum Arriving {
  all,

  /// Some may turn out to be there already, or be left out.
  some,

  /// None. They are only compared with those that are there.
  none,
}

/// The photos in one subfolder, or on their way there.
@immutable
class FolderFill {
  /// Before sorting: [total] photos are meant for the subfolder.
  const FolderFill.planned(this.total, {this.arriving = Arriving.all})
      : there = null,
        held = 0;

  /// After sorting: of [total] photos, [there] are in the subfolder now and
  /// [held] could not get in.
  const FolderFill.sorted(
    this.total, {
    required int this.there,
    this.held = 0,
  }) : arriving = Arriving.all;

  final int total;
  final Arriving arriving;
  final int? there;
  final int held;

  /// The photos that are in the subfolder, or will be.
  int get count => there ?? total;

  @override
  bool operator ==(Object other) =>
      other is FolderFill &&
      other.total == total &&
      other.arriving == arriving &&
      other.there == there &&
      other.held == held;

  @override
  int get hashCode => Object.hash(total, arriving, there, held);
}

/// The sorted folder, drawn as the tree it will become.
///
/// Every photo is a frame, as on a contact sheet: empty while it is only
/// planned, filled once it is in its folder, yellow when it could not get in.
/// The same drawing thus announces a sort and reports on it.
class FolderDrawing extends StatelessWidget {
  const FolderDrawing({
    super.key,
    required this.name,
    required this.subfolders,
    required this.sheetHeight,
    this.size,
    this.staying,
  });

  /// The folder that holds the [subfolders].
  final String name;

  /// By name. Null stands for photos that are still being counted.
  final Map<String, FolderFill?> subfolders;

  /// How high the sheet of frames below each subfolder is. It never depends on
  /// the number of photos, so that nothing moves when the count comes in.
  final double sheetHeight;

  /// How much space the photos take, for example `143 MB`.
  final String? size;

  /// What is in the folder besides and stays there.
  final String? staying;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sheet = Size(constraints.maxWidth - _contentIndent, sheetHeight);
        // One grid for both, so that equal areas mean equal numbers.
        final grid = FrameGrid.fit(
          subfolders.values.fold(0, (n, fill) => math.max(n, fill?.total ?? 0)),
          sheet,
        );
        final staying = this.staying;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              label: size == null ? name : '$name, $size',
              excludeSemantics: true,
              child: Row(
                children: [
                  const Icon(Icons.folder, size: 20, color: AppColors.inkMuted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MiddleEllipsis(name, style: text.headlineSmall),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    size ?? '',
                    style:
                        DataText.medium.copyWith(color: AppColors.inkMuted),
                  ),
                ],
              ),
            ),
            for (final MapEntry(key: name, value: fill) in subfolders.entries)
              _Subfolder(
                name: name,
                fill: fill,
                grid: grid,
                sheet: sheet,
                isLast: staying == null && name == subfolders.keys.last,
              ),
            if (staying != null)
              _Branch(
                isLast: true,
                lineHeight: 22,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(
                      width: _contentIndent - _branchIndent,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Icon(
                          Icons.insert_drive_file_outlined,
                          size: 20,
                          color: AppColors.inkFaint,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        staying,
                        style: text.bodyMedium
                            ?.copyWith(color: AppColors.inkMuted),
                      ),
                    ),
                  ],
                ),
              ),
            if (grid.photosPerFrame > 1)
              Padding(
                padding: const EdgeInsets.only(left: _contentIndent, top: 12),
                child: Text(
                  'Each frame stands for ${photos(grid.photosPerFrame)}',
                  style: DataText.small.copyWith(color: AppColors.inkFaint),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The middle of the folder icon, where the trunk of the tree starts.
const _trunkX = 9.0;

/// Where what hangs on the trunk begins, and where its text does.
const _branchIndent = 30.0;
const _contentIndent = 60.0;

/// A subfolder with the frames in it.
class _Subfolder extends StatelessWidget {
  const _Subfolder({
    required this.name,
    required this.fill,
    required this.grid,
    required this.sheet,
    required this.isLast,
  });

  final String name;
  final FolderFill? fill;
  final FrameGrid grid;
  final Size sheet;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final fill = this.fill;
    final isPlanned = fill?.there == null;
    final isPartial = fill != null && fill.count < fill.total;
    final arriving =
        fill == null || fill.total == 0 ? Arriving.all : fill.arriving;
    final quiet = DataText.medium.copyWith(color: AppColors.inkMuted);
    return _Branch(
      isLast: isLast,
      lineHeight: 34,
      child: Semantics(
        label: switch (fill) {
          null => name,
          _ when isPartial =>
            '$name, ${formatCount(fill.count)} of ${photos(fill.total)}',
          _ => switch (arriving) {
              Arriving.all => '$name, ${photos(fill.total)}',
              Arriving.some => '$name, up to ${photos(fill.total)}',
              Arriving.none => '$name, ${photos(fill.total)} to compare',
            },
        },
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isPlanned ? Icons.folder_outlined : Icons.folder,
                  size: 20,
                  color: AppColors.inkMuted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  // With very large text the count goes below the name.
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text(
                        name,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      Text.rich(
                        TextSpan(
                          children: [
                            if (fill != null) ...[
                              if (arriving == Arriving.some)
                                TextSpan(text: 'up to  ', style: quiet),
                              TextSpan(text: formatCount(fill.count)),
                              if (arriving == Arriving.none)
                                TextSpan(text: '  to compare', style: quiet),
                              if (isPartial)
                                TextSpan(
                                  text: '  of ${formatCount(fill.total)}',
                                  style: quiet,
                                ),
                            ],
                          ],
                        ),
                        style: DataText.large.copyWith(
                          color: fill?.count == 0 ? AppColors.inkFaint : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(
                left: _contentIndent - _branchIndent,
                top: 8,
              ),
              child: RepaintBoundary(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: isPlanned ? 0 : 1),
                  duration: motionOf(context),
                  builder: (context, landed, _) => CustomPaint(
                    size: sheet,
                    painter: _FramesPainter(fill, grid, landed),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Hangs [child] on the trunk that comes down from the folder above.
class _Branch extends StatelessWidget {
  const _Branch({
    required this.child,
    required this.lineHeight,
    required this.isLast,
  });

  final Widget child;

  /// Height of the first line of [child] at normal text size. The branch meets
  /// the middle of it.
  final double lineHeight;

  /// Ends the trunk here.
  final bool isLast;

  static const _gap = 18.0;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BranchPainter(
        meetsAt:
            _gap + MediaQuery.textScalerOf(context).scale(lineHeight) / 2,
        isLast: isLast,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: _branchIndent, top: _gap),
        child: child,
      ),
    );
  }
}

class _BranchPainter extends CustomPainter {
  const _BranchPainter({required this.meetsAt, required this.isLast});

  final double meetsAt;
  final bool isLast;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = AppColors.line;
    final y = meetsAt.floorToDouble();
    canvas
      ..drawRect(
        Rect.fromLTRB(_trunkX, 4, _trunkX + 1, isLast ? y + 1 : size.height + 4),
        paint,
      )
      ..drawRect(Rect.fromLTRB(_trunkX, y, _branchIndent - 6, y + 1), paint);
  }

  @override
  bool shouldRepaint(_BranchPainter old) =>
      old.meetsAt != meetsAt || old.isLast != isLast;
}

/// How large to draw the frames, and where, so that all of them fit.
@immutable
class FrameGrid {
  const FrameGrid({
    required this.frame,
    required this.pitch,
    required this.columns,
    required this.rows,
    this.photosPerFrame = 1,
  });

  /// The largest frames of which [count] fit into [area].
  factory FrameGrid.fit(int count, Size area) {
    for (var height = 24; ; height--) {
      // Whole pixels, or small frames would blur.
      final width = area.width.floor();
      final frame = Size((height * 1.5).roundToDouble(), height.toDouble());
      final gap = math.min(5, height ~/ 4 + 1);
      final columns = math.max(1, (width + gap) ~/ (frame.width + gap));
      final rows = math.max(1, (area.height + gap) ~/ (frame.height + gap));
      // Where even the smallest frames are too many, each has to stand for
      // several photos: 2, 5, 10, 20, 50 and so on.
      final photosPerFrame = _roundUp(count / (columns * rows));
      if (photosPerFrame > 1 && height > 2) continue;

      // Whatever is left of a row goes between its frames, so that they line up
      // with both edges. In narrow gaps the difference would show.
      final spreads = gap >= 3 && columns > 1;
      return FrameGrid(
        frame: frame,
        pitch: Size(
          spreads
              ? (width - frame.width) / (columns - 1)
              : frame.width + gap,
          frame.height + gap,
        ),
        columns: columns,
        rows: rows,
        photosPerFrame: photosPerFrame,
      );
    }
  }

  static int _roundUp(double value) {
    for (var step = 1; ; step *= 10) {
      for (final factor in const [1, 2, 5]) {
        if (value <= step * factor) return step * factor;
      }
    }
  }

  final Size frame;

  /// From one frame to the next, across and down.
  final Size pitch;
  final int columns;
  final int rows;
  final int photosPerFrame;

  int framesFor(int photos) => (photos / photosPerFrame).ceil();

  Rect rectOf(int index) => Rect.fromLTWH(
        (index % columns * pitch.width).roundToDouble(),
        index ~/ columns * pitch.height,
        frame.width,
        frame.height,
      );

  @override
  bool operator ==(Object other) =>
      other is FrameGrid &&
      other.frame == frame &&
      other.pitch == pitch &&
      other.columns == columns &&
      other.rows == rows &&
      other.photosPerFrame == photosPerFrame;

  @override
  int get hashCode => Object.hash(frame, pitch, columns, rows, photosPerFrame);
}

class _FramesPainter extends CustomPainter {
  const _FramesPainter(this.fill, this.grid, this.landed);

  /// Null while the photos are being counted, which draws a faint sheet.
  final FolderFill? fill;
  final FrameGrid grid;

  /// 0 for the plan, 1 for the result, in between while one turns into the
  /// other.
  final double landed;

  /// Lighter than the lines of the tree, so that empty frames count for more.
  static const _waiting = Color(0xFF5C6572);

  @override
  void paint(Canvas canvas, Size size) {
    final fill = this.fill;
    if (fill == null) {
      final all = grid.columns * grid.rows;
      _draw(canvas, 0, all, AppColors.line, isEmpty: true);
      return;
    }
    final frames = grid.framesFor(fill.total);
    final there = fill.there ?? 0;
    // A single photo that needs a look must show, however many it shares its
    // frame with.
    final held = math.min(frames, grid.framesFor(fill.held));
    final filled = there >= fill.total
        ? frames
        : math.min(frames - held, there ~/ grid.photosPerFrame);

    _draw(canvas, 0, frames, _waiting, isEmpty: true);
    if (landed == 0) return;
    Color land(Color color) => color.withValues(alpha: landed);
    _draw(canvas, 0, filled, land(AppColors.inkMuted));
    _draw(canvas, filled, filled + held, land(AppColors.sun));
  }

  void _draw(
    Canvas canvas,
    int from,
    int to,
    Color color, {
    bool isEmpty = false,
  }) {
    if (from >= to) return;
    // Anything smaller has no inside to leave empty.
    final isOutline = isEmpty && grid.frame.height >= 5;
    final path = Path()..fillType = PathFillType.evenOdd;
    for (var i = from; i < to; i++) {
      final rect = grid.rectOf(i);
      path.addRect(rect);
      if (isOutline) path.addRect(rect.deflate(1));
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_FramesPainter old) =>
      old.fill != fill || old.grid != grid || old.landed != landed;
}
