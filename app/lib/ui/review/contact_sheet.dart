import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';
import '../widgets/middle_ellipsis.dart';
import 'decision_look.dart';
import 'review_state.dart';
import 'thumbnail.dart';

/// All photos that pass the filter at a glance, to decide on or to open.
class ContactSheet extends ConsumerStatefulWidget {
  const ContactSheet({super.key, required this.compact});

  final bool compact;

  @override
  ConsumerState<ContactSheet> createState() => ContactSheetState();
}

/// Height of a photo's name with the space above it.
double _captionHeight(BuildContext context) =>
    6 + MediaQuery.textScalerOf(context).scale(16);

class ContactSheetState extends ConsumerState<ContactSheet> {
  static const _gap = 12.0;

  ScrollController? _controller;
  Size _viewport = Size.zero;
  int _columns = 1;
  double _rowHeight = 1;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      cullControllerProvider.select((s) => s.index),
      (_, _) => _reveal(),
    );
    ref.listenManual(
      cullControllerProvider.select((s) => s.filter),
      (_, _) => _revealAfterLayout(),
    );
    ref.listenManual(visiblePhotosProvider, (before, _) {
      if (before != null && _selectionInSight(before)) _revealAfterLayout();
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  /// Goes [rows] rows up or down in the same column.
  void moveRows(int rows) {
    final photos = ref.read(visiblePhotosProvider);
    if (photos.isEmpty) return;
    final position = _position(photos);
    var target = position + rows * _columns;
    // A last row that is not full still has to be reachable from all of the
    // row above it.
    if (target >= photos.length &&
        position ~/ _columns < (photos.length - 1) ~/ _columns) {
      target = photos.length - 1;
    }
    if (target < 0 || target >= photos.length) return;
    ref.read(cullControllerProvider.notifier).goto(photos[target]);
  }

  /// Where the current photo is on the sheet, or would be if the filter did
  /// not hide it.
  int _position(List<int> photos) {
    final index = ref.read(cullControllerProvider).index;
    final position = photos.indexWhere((i) => i >= index);
    return position < 0 ? photos.length - 1 : position;
  }

  double _topOf(int position) =>
      _gap + position ~/ _columns * (_rowHeight + _gap);

  /// Whether any of the current photo can be seen. A sheet that was scrolled
  /// away from it stays where it is, whatever happens to its photos and size.
  bool _selectionInSight(List<int> photos) {
    final controller = _controller;
    if (controller == null || !controller.hasClients) return false;
    final top = _topOf(_position(photos));
    return top + _rowHeight > controller.offset &&
        top < controller.offset + _viewport.height;
  }

  /// The sheet is laid out anew with the next frame.
  void _revealAfterLayout() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());

  /// Scrolls no further than it takes to see all of the current photo.
  void _reveal() {
    final controller = _controller;
    if (!mounted || controller == null || !controller.hasClients) return;
    final photos = ref.read(visiblePhotosProvider);
    if (photos.isEmpty) return;
    final top = _topOf(_position(photos)) - _gap;
    final bottom = top + _rowHeight + 2 * _gap;
    final offset = controller.offset;
    final target = top < offset
        ? top
        : bottom > offset + _viewport.height
            ? bottom - _viewport.height
            : null;
    if (target == null) return;
    if ((target - offset).abs() > _viewport.height ||
        MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(target);
    } else {
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
  }

  void _layOut(Size viewport) {
    if (viewport == _viewport) return;
    final photos = ref.read(visiblePhotosProvider);
    final follow = _selectionInSight(photos);
    final firstSeen = _controller == null
        ? 0
        : ((_controller!.offset - _gap) / (_rowHeight + _gap)).round() *
            _columns;
    final grid = (_columns, _rowHeight);

    _viewport = viewport;
    final width = viewport.width - _gap;
    _columns = math.max(2, width ~/ (widget.compact ? 118 : 200));
    final frame = width / _columns - _gap;
    _rowHeight = (frame * 0.75 + _captionHeight(context)).ceilToDouble();
    if (_controller == null) {
      final middle = _topOf(_position(photos)) + _rowHeight / 2;
      final rows = (photos.length / _columns).ceil();
      final length = _gap + rows * (_rowHeight + _gap);
      _controller = ScrollController(
        initialScrollOffset: (middle - viewport.height / 2)
            .clamp(0.0, math.max(0.0, length - viewport.height)),
      );
    } else if (follow) {
      _revealAfterLayout();
    } else if ((_columns, _rowHeight) != grid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final position = _controller!.position;
        position.jumpTo(
          math.min(_topOf(firstSeen) - _gap, position.maxScrollExtent),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = ref.watch(visiblePhotosProvider);
    final pairs = ref.watch(cullControllerProvider.select((s) => s.pairs));
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return ColoredBox(
      color: AppColors.stage,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _layOut(constraints.biggest);
          final frame = (_viewport.width - _gap) / _columns - _gap;
          return GridView.builder(
            controller: _controller,
            padding: const EdgeInsets.all(_gap),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: _columns,
              mainAxisExtent: _rowHeight,
              mainAxisSpacing: _gap,
              crossAxisSpacing: _gap,
            ),
            itemCount: photos.length,
            itemBuilder: (context, i) => _Cell(
              photos[i],
              pairs[photos[i]],
              // The size the filmstrip uses is enough on most screens, and
              // then the photos are there already.
              extent: frame * pixelRatio > 280 ? 512 : 256,
            ),
          );
        },
      ),
    );
  }
}

class _Cell extends ConsumerStatefulWidget {
  const _Cell(this.index, this.photo, {required this.extent});

  final int index;
  final PhotoPair photo;
  final int extent;

  @override
  ConsumerState<_Cell> createState() => _CellState();
}

class _CellState extends ConsumerState<_Cell> {
  bool _hovered = false;

  void _open() {
    ref.read(cullControllerProvider.notifier)
      ..goto(widget.index)
      ..setLayout(ReviewLayout.single);
  }

  /// The first tap selects and the second opens. With a finger the second may
  /// come any time later, because there is no other way to open a photo.
  void _onTap(SerialTapUpDetails details, {required bool current}) {
    if (details.count > 1 ||
        (current && details.kind == PointerDeviceKind.touch)) {
      _open();
    } else {
      ref.read(cullControllerProvider.notifier).goto(widget.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final _Cell(:index, :photo) = widget;
    final flag =
        ref.watch(cullControllerProvider.select((s) => s.flagOf(photo)));
    final current =
        ref.watch(cullControllerProvider.select((s) => s.index == index));
    final caption = _captionHeight(context);

    return Semantics(
      button: true,
      selected: current,
      label: '${photo.id}, ${flag.word}',
      onTap: _open,
      excludeSemantics: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Stack(
          children: [
            Positioned.fill(
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  SerialTapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                          SerialTapGestureRecognizer>(
                    SerialTapGestureRecognizer.new,
                    (recognizer) => recognizer.onSerialTapUp =
                        (details) => _onTap(details, current: current),
                  ),
                },
                child: Column(
                  children: [
                    Expanded(
                      child: Align(
                        // Right above its name, whatever its shape.
                        alignment: Alignment.bottomCenter,
                        child: Thumbnail(
                          photo: photo,
                          flag: flag,
                          current: current,
                          extent: widget.extent,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: caption,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: MiddleEllipsis(
                          photo.id,
                          style: DataText.small.copyWith(
                            color: current ? AppColors.ink : AppColors.inkMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Beside the detector and not inside it, which would claim every
            // tap on the buttons for itself.
            if (_hovered)
              Positioned(
                right: 6,
                bottom: caption + 6,
                child: _HoverButtons(index: index, flag: flag),
              ),
          ],
        ),
      ),
    );
  }
}

/// Decides on the photo under the pointer, whichever one is current.
class _HoverButtons extends ConsumerWidget {
  const _HoverButtons({required this.index, required this.flag});

  final int index;
  final CullFlag flag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ExcludeFocus(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          for (final choice in [CullFlag.skip, CullFlag.keep])
            IconButton(
              onPressed: () =>
                  ref.read(cullControllerProvider.notifier).setFlagAt(
                        index,
                        choice == flag ? CullFlag.undecided : choice,
                      ),
              tooltip: choice == flag
                  ? 'Clear the decision'
                  : choice == CullFlag.keep
                      ? 'Keep'
                      : 'Skip',
              icon: Icon(choice.icon, size: 20),
              style: IconButton.styleFrom(
                fixedSize: const Size.square(34),
                minimumSize: const Size.square(34),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                backgroundColor:
                    choice == flag ? choice.color : AppColors.panel,
                foregroundColor:
                    choice == flag ? AppColors.onBright : choice.color,
              ),
            ),
        ],
      ),
    );
  }
}
