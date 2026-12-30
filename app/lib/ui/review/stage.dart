import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';
import '../widgets/key_cap.dart';
import 'decision_look.dart';
import 'review_state.dart';
import 'stage_images.dart';
import 'stage_zoom.dart';

/// Space between two photos while one is swiped away.
const _swipeGap = 24.0;

/// The photo being decided on, as large as the window allows.
class Stage extends ConsumerStatefulWidget {
  const Stage({
    super.key,
    required this.compact,
    required this.zoom,
    required this.images,
  });

  final bool compact;
  final StageZoom zoom;
  final StageImages images;

  @override
  ConsumerState<Stage> createState() => StageState();
}

class StageState extends ConsumerState<Stage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _zoomMotion;
  Matrix4Tween? _zoomPath;

  /// How far the photo is moved to the side by a swipe.
  late final AnimationController _swipe;
  bool _swiping = false;

  /// The photo next to the current one during a swipe.
  PhotoPair? _beside;

  Offset? _pointer;
  Offset? _doubleTapAt;

  /// The edge the pointer is near: -1 is the left, 1 the right one.
  final _edge = ValueNotifier(0);

  // Kept, so that they are left alone when the photo changes. They follow by
  // themselves what concerns them.
  late final _decision = _Decision(zoom: widget.zoom);
  late var _controls = _buildControls();

  List<Widget> _buildControls() => [
        _EdgeButton(edge: _edge, forward: false),
        _EdgeButton(edge: _edge, forward: true),
        _ZoomStatus(zoom: widget.zoom, compact: widget.compact),
      ];

  /// Whether another screen is in front of the stage.
  bool _covered = false;
  Size _viewport = Size.zero;
  double _pixelRatio = 1;
  Timer? _resizing;

  /// The photo on the stage and the file it is shown from.
  ({String id, String path})? _shown;
  ValueListenable<StagePhoto>? _shownPhoto;

  /// The id of the photo whose size the zoom was told last.
  String? _sizedPhoto;
  final _exposures = <String, ProviderSubscription<Object?>>{};
  late bool _zoomed = widget.zoom.zoomed;
  late bool _hold = widget.zoom.hold;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _zoomMotion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    )..addListener(_stepZoom);
    _swipe = AnimationController.unbounded(vsync: this);
    if (!widget.zoom.hold) widget.zoom.reset();
    widget.zoom.addListener(_onZoom);
    ref.listenManual(
      cullControllerProvider.select((s) => s.currentPair),
      (_, _) => _onPhotoChanged(),
    );
    ref.listenManual(
      cullControllerProvider.select((s) => (s.source, s.filter, s.flags)),
      (_, _) => _load(),
    );
  }

  @override
  void didUpdateWidget(Stage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.compact != oldWidget.compact) _controls = _buildControls();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Animations are off on a screen that nobody can see.
    final covered = !TickerMode.valuesOf(context).enabled;
    if (covered == _covered) return;
    _covered = covered;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _covered ? _rest() : _load();
    });
  }

  @override
  void didHaveMemoryPressure() =>
      ref.read(previewRepositoryProvider).releaseMemory();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.zoom.removeListener(_onZoom);
    _rest();
    _resizing?.cancel();
    _zoomMotion.dispose();
    _swipe.dispose();
    _edge.dispose();
    super.dispose();
  }

  // ---- Loading -------------------------------------------------------------

  /// Takes note of the size of the stage, which is only known in layout.
  void _measure(Size viewport, double pixelRatio) {
    if (viewport == _viewport && pixelRatio == _pixelRatio) return;
    final first = _viewport.isEmpty;
    _viewport = viewport;
    _pixelRatio = pixelRatio;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.zoom.resize(_viewport, _pixelRatio);
      if (first) return _load();
      // While the window is being resized the photo is stretched along.
      // Decoding it for every size on the way would only hold that up.
      _resizing?.cancel();
      _resizing = Timer(const Duration(milliseconds: 120), _load);
    });
  }

  void _onPhotoChanged() {
    _zoomMotion.stop();
    _swiping = false;
    _beside = null;
    _swipe.value = 0;
    if (!widget.zoom.hold) widget.zoom.reset();
    _load();
  }

  /// Loads what the stage shows, and ahead of time what it is likely to show
  /// next, at exactly the size it will be shown at.
  void _load() {
    final state = ref.read(cullControllerProvider);
    final photo = state.currentPair;
    if (photo == null || _viewport.isEmpty || _covered) return;

    final path = previewPathFor(photo, state.source);
    final next = likelyNext(state);
    if (path != _shown?.path) {
      _shown = (id: photo.id, path: path);
      _shownPhoto?.removeListener(_showSize);
      _shownPhoto = widget.images.photo(path)..addListener(_showSize);
      _showSize();
      // Reading it ahead of time may have failed only because its drive was
      // gone for a moment.
      if (_shownPhoto!.value.unavailable) _tryAgain();
    }
    widget.images.update(
      [
        StageRequest(path, full: _zoomed),
        for (final photo in next)
          StageRequest(
            previewPathFor(photo, state.source),
            full: _zoomed && _hold,
          ),
      ],
      stage: stagePixels(_viewport, _pixelRatio),
      spare: _otherPath(photo, path),
    );

    // Subscribing is what reads the exposure and keeps it at hand.
    final wanted = {
      for (final photo in [photo, ...next]) photo.primary.path,
    };
    _exposures.removeWhere((path, subscription) {
      if (wanted.contains(path)) return false;
      subscription.close();
      return true;
    });
    for (final path in wanted) {
      _exposures[path] ??= ref.listenManual(exifProvider(path), (_, _) {});
    }
  }

  /// Gives back what is only needed while the photo is in sight.
  void _rest() {
    _shownPhoto?.removeListener(_showSize);
    _shown = _shownPhoto = null;
    widget.images.rest();
  }

  /// Reads the photo on the stage once more.
  void _tryAgain() {
    final CullState(:currentPair, :source) = ref.read(cullControllerProvider);
    if (currentPair == null) return;
    ref
      ..invalidate(previewProvider(previewPathFor(currentPair, source)))
      ..invalidate(exifProvider(currentPair.primary.path));
  }

  /// The RAW of a photo shown from its JPG, or the other way round.
  static String? _otherPath(PhotoPair photo, String path) => photo.isPair
      ? (path == photo.jpg!.path ? photo.raw!.path : photo.jpg!.path)
      : null;

  /// Tells the zoom how large the photo is, once that has been read.
  void _showSize() {
    final (id, size) = (_shown?.id, _shownPhoto?.value.size);
    if (size == null) return;
    widget.zoom.show(size, samePhoto: id == _sizedPhoto);
    _sizedPhoto = id;
  }

  // ---- Zoom ----------------------------------------------------------------

  /// Goes to 100% around [at], else around the pointer, or back to the whole
  /// photo.
  void toggleZoom([Offset? at]) {
    final target = widget.zoom.toggled(at ?? _pointer);
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.zoom.value = target;
      return;
    }
    _zoomPath = Matrix4Tween(begin: widget.zoom.value, end: target);
    _zoomMotion.forward(from: 0);
  }

  void _stepZoom() {
    final path = _zoomPath;
    if (path == null) return;
    widget.zoom.value =
        path.transform(Curves.easeOut.transform(_zoomMotion.value));
  }

  void _onZoom() {
    final zoom = widget.zoom;
    if (zoom.zoomed == _zoomed && zoom.hold == _hold) return;
    setState(() {
      _zoomed = zoom.zoomed;
      _hold = zoom.hold;
    });
    _load();
  }

  // ---- Swiping -------------------------------------------------------------

  void _onInteractionStart(ScaleStartDetails details) {
    _zoomMotion.stop();
    _swiping = !_zoomed &&
        details.kind == PointerDeviceKind.touch &&
        details.pointerCount == 1;
    if (_swiping) _swipe.stop();
  }

  void _onInteractionUpdate(ScaleUpdateDetails details) {
    if (!_swiping) return;
    final offset = _swipe.value + details.focalPointDelta.dx;
    final beside = _photoBeside(offset);
    // At either end of the shoot the photo gives way, but does not leave.
    _swipe.value =
        beside == null ? _swipe.value + details.focalPointDelta.dx / 3 : offset;
    _beside = beside;
  }

  void _onInteractionEnd(ScaleEndDetails details) {
    if (!_swiping) return;
    _swiping = false;
    final offset = _swipe.value;
    final speed = details.velocity.pixelsPerSecond.dx;
    final flung = speed.abs() > 300 && speed.sign == offset.sign;
    final leaves = details.pointerCount == 0 &&
        _beside != null &&
        (flung || offset.abs() > _viewport.width / 4);
    if (leaves) {
      final state = ref.read(cullControllerProvider);
      final leaving = state.currentPair;
      // The photo that slides in is the current one from here on, so that a
      // decision made while it is still moving is a decision about it.
      ref.read(cullControllerProvider.notifier).nav(offset < 0 ? 1 : -1);
      _beside = leaving;
      _swipe.value = offset - offset.sign * (_viewport.width + _swipeGap);
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _swipe.value = 0;
    } else {
      _swipe.animateTo(
        0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    }
  }

  PhotoPair? _photoBeside(double offset) {
    final state = ref.read(cullControllerProvider);
    final index = state.nextVisible(state.index, forward: offset < 0);
    return index == null ? null : state.pairs[index];
  }

  // ---- Pointer -------------------------------------------------------------

  void _onHover(PointerHoverEvent event) {
    final x = event.localPosition.dx;
    _pointer = event.localPosition;
    final reach = math.min(140.0, _viewport.width * 0.2);
    _edge.value = x < reach
        ? -1
        : x > _viewport.width - reach
            ? 1
            : 0;
  }

  void _onExit(PointerExitEvent event) {
    _pointer = null;
    _edge.value = 0;
  }

  @override
  Widget build(BuildContext context) {
    final photo =
        ref.watch(cullControllerProvider.select((s) => s.currentPair));
    final source = ref.watch(cullControllerProvider.select((s) => s.source));
    if (photo == null) return const SizedBox.expand();

    final path = previewPathFor(photo, source);
    final otherPath = _otherPath(photo, path);
    return MouseRegion(
      cursor: _zoomed ? SystemMouseCursors.grab : MouseCursor.defer,
      onHover: _onHover,
      onExit: _onExit,
      child: ColoredBox(
        color: AppColors.stage,
        child: ClipRect(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _measure(
                constraints.biggest,
                MediaQuery.devicePixelRatioOf(context),
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
                    onDoubleTap: () => toggleZoom(_doubleTapAt),
                    child: AnimatedBuilder(
                      animation: _swipe,
                      builder: _besideEachOther,
                      child: InteractiveViewer(
                        transformationController: widget.zoom,
                        minScale: 1,
                        // The zoom knows how close is close enough.
                        maxScale: double.infinity,
                        onInteractionStart: _onInteractionStart,
                        onInteractionUpdate: _onInteractionUpdate,
                        onInteractionEnd: _onInteractionEnd,
                        child: _Photo(
                          key: ValueKey(photo.id),
                          photo: photo,
                          image: widget.images.photo(path),
                          standIn: otherPath == null
                              ? null
                              : widget.images.photo(otherPath),
                          closeUp: _zoomed,
                        ),
                      ),
                    ),
                  ),
                  _decision,
                  _NotSharpYet(
                    key: ValueKey(path),
                    image: widget.images.photo(path),
                    unavailable: (problem) => _Unavailable(
                      problem,
                      photo: photo,
                      path: path,
                      onTryAgain: _tryAgain,
                    ),
                  ),
                  ..._controls,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// The current photo, and during a swipe the one it changes places with.
  Widget _besideEachOther(BuildContext context, Widget? current) {
    final offset = _swipe.value;
    final beside = _beside;
    return Stack(
      fit: StackFit.expand,
      children: [
        Transform.translate(offset: Offset(offset, 0), child: current),
        if (offset != 0 && beside != null)
          Transform.translate(
            offset: Offset(
              offset - offset.sign * (_viewport.width + _swipeGap),
              0,
            ),
            child: _Photo(
              photo: beside,
              image: widget.images.photo(
                previewPathFor(beside, ref.read(cullControllerProvider).source),
              ),
            ),
          ),
      ],
    );
  }
}

/// One photo fitted to the stage. Its thumbnail takes its place, enlarged,
/// until something sharper is there.
class _Photo extends StatelessWidget {
  const _Photo({
    super.key,
    required this.photo,
    required this.image,
    this.standIn,
    this.closeUp = false,
  });

  final PhotoPair photo;
  final ValueListenable<StagePhoto> image;

  /// The other version of a RAW+JPG pair, shown while [image] loads.
  final ValueListenable<StagePhoto>? standIn;
  final bool closeUp;

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => ValueListenableBuilder(
        valueListenable: image,
        builder: (context, shown, _) {
          if (shown.unavailable) return const SizedBox.expand();
          final other = standIn?.value;
          final size = shown.size ?? other?.size;
          final sharpest =
              _pick(shown) ?? (other == null ? null : _pick(other));
          return Stack(
            children: [
              Positioned.fromRect(
                rect: size == null
                    ? Offset.zero & constraints.biggest
                    : fittedRect(size, constraints.biggest, pixelRatio),
                child: sharpest != null
                    ? RawImage(
                        image: sharpest,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.medium,
                      )
                    : Image(
                        image: PhotoThumbnail(photo),
                        // Small thumbnails come with black bars. They fall
                        // away once the shape of the photo is known.
                        fit: size == null ? BoxFit.contain : BoxFit.cover,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  ui.Image? _pick(StagePhoto photo) =>
      closeUp ? photo.full ?? photo.fitted : photo.fitted ?? photo.full;
}

/// The decision on the photo: a mark in its corner, and while the decision is
/// new also a frame around it, which is noticed without looking for it.
class _Decision extends ConsumerStatefulWidget {
  const _Decision({required this.zoom});

  final StageZoom zoom;

  @override
  ConsumerState<_Decision> createState() => _DecisionState();
}

class _DecisionState extends ConsumerState<_Decision>
    with SingleTickerProviderStateMixin {
  late final AnimationController _landing;

  /// The mark settles while the frame is there, which then fades.
  late final CurvedAnimation _settle;
  late final CurvedAnimation _fade;

  @override
  void initState() {
    super.initState();
    _landing = AnimationController(
      vsync: this,
      duration: advanceDelay * 2,
      value: 1,
    );
    _settle = CurvedAnimation(
      parent: _landing,
      curve: const Interval(0, 0.5, curve: Curves.easeOut),
    );
    _fade = CurvedAnimation(parent: _landing, curve: const Interval(0.5, 1));
  }

  @override
  void dispose() {
    _settle.dispose();
    _fade.dispose();
    _landing.dispose();
    super.dispose();
  }

  static (PhotoPair?, CullFlag) _select(CullState state) {
    final photo = state.currentPair;
    return (photo, photo == null ? CullFlag.undecided : state.flagOf(photo));
  }

  @override
  Widget build(BuildContext context) {
    final (_, flag) = ref.watch(cullControllerProvider.select(_select));
    ref.listen(cullControllerProvider.select(_select), (before, now) {
      final decided = before?.$1 == now.$1 && now.$2 != CullFlag.undecided;
      if (decided && !MediaQuery.disableAnimationsOf(context)) {
        _landing.forward(from: 0);
      } else {
        _landing.value = 1;
      }
    });
    if (flag == CullFlag.undecided) return const SizedBox.shrink();

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([_landing, widget.zoom]),
        builder: (context, mark) => Stack(
          children: [
            Positioned.fromRect(
              rect: widget.zoom.photoRect,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: flag.color.withValues(alpha: 1 - _fade.value),
                    width: 4,
                  ),
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Transform.scale(
                    alignment: Alignment.topLeft,
                    scale: 1.4 - 0.4 * _settle.value,
                    child: mark,
                  ),
                ),
              ),
            ),
          ],
        ),
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
          decoration: BoxDecoration(
            color: flag.color,
            borderRadius: const BorderRadius.all(AppRadius.control),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(flag.icon, size: 18, color: AppColors.onBright),
              const SizedBox(width: 4),
              Text(
                flag.word,
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(color: AppColors.onBright),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says so when a photo takes long to become sharp, so that an enlarged
/// thumbnail is not mistaken for a photo that is out of focus. Makes way for
/// [unavailable] when it turns out that there is nothing to show.
class _NotSharpYet extends StatefulWidget {
  const _NotSharpYet({
    super.key,
    required this.image,
    required this.unavailable,
  });

  final ValueListenable<StagePhoto> image;
  final Widget Function(PhotoProblem problem) unavailable;

  @override
  State<_NotSharpYet> createState() => _NotSharpYetState();
}

class _NotSharpYetState extends State<_NotSharpYet> {
  late final Timer _timer;
  bool _late = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(milliseconds: 400),
      () => setState(() => _late = true),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: widget.image,
      builder: (context, shown, _) {
        if (shown.problem case final problem?) {
          return widget.unavailable(problem);
        }
        if (shown.sharp || !_late) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.bottomCenter,
          child: _StageChip(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Loading the sharp version',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Stands in for a photo of which nothing can be shown, and says why.
class _Unavailable extends ConsumerWidget {
  const _Unavailable(
    this.problem, {
    required this.photo,
    required this.path,
    required this.onTryAgain,
  });

  final PhotoProblem problem;
  final PhotoPair photo;
  final String path;
  final VoidCallback onTryAgain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isRaw = path == photo.raw?.path;
    final unreadable = problem == PhotoProblem.unreadable;
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.image_not_supported_outlined,
              size: 36,
              color: AppColors.inkFaint,
            ),
            const SizedBox(height: 12),
            Text(
              switch (problem) {
                PhotoProblem.unreadable when isRaw =>
                  'This RAW file can’t be read',
                PhotoProblem.unreadable => 'This JPG can’t be read',
                PhotoProblem.noPreview when isRaw =>
                  'This RAW file has no preview to show',
                PhotoProblem.noPreview => 'This JPG can’t be shown',
              },
              textAlign: TextAlign.center,
              style: text.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              unreadable
                  ? 'It may have been moved, or its drive may be disconnected.'
                  : 'You can still keep or skip the photo.',
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: AppColors.inkMuted),
            ),
            if (unreadable || photo.isPair) ...[
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (unreadable)
                    OutlinedButton(
                      onPressed: onTryAgain,
                      child: const Text('Try again'),
                    ),
                  if (photo.isPair)
                    OutlinedButton(
                      onPressed: () => ref
                          .read(cullControllerProvider.notifier)
                          .setSource(isRaw ? PhotoSource.jpg : PhotoSource.raw),
                      child: Text(isRaw ? 'Show the JPG' : 'Show the RAW'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Leads to the previous or next photo. Appears when the pointer comes near
/// that edge of the stage, or when it has the keyboard focus.
class _EdgeButton extends ConsumerStatefulWidget {
  const _EdgeButton({required this.edge, required this.forward});

  final ValueListenable<int> edge;
  final bool forward;

  @override
  ConsumerState<_EdgeButton> createState() => _EdgeButtonState();
}

class _EdgeButtonState extends ConsumerState<_EdgeButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final forward = widget.forward;
    final possible = ref.watch(
      cullControllerProvider
          .select((s) => s.nextVisible(s.index, forward: forward) != null),
    );
    if (!possible) return const SizedBox.shrink();
    void go() =>
        ref.read(cullControllerProvider.notifier).nav(forward ? 1 : -1);

    return Align(
      alignment: forward ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.all(12),
        // A screen reader finds the button also while it is hidden, and has to
        // be able to press it then.
        child: MergeSemantics(
          child: Semantics(
            onTap: go,
            child: ValueListenableBuilder(
              valueListenable: widget.edge,
              builder: (context, edge, button) {
                final visible = _focused || edge == (forward ? 1 : -1);
                return IgnorePointer(
                  ignoring: !visible,
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: motionOf(context),
                    alwaysIncludeSemantics: true,
                    child: button,
                  ),
                );
              },
              child: Focus(
                canRequestFocus: false,
                onFocusChange: (focused) => setState(() => _focused = focused),
                child: IconButton(
                  onPressed: go,
                  tooltip: forward ? 'Next photo' : 'Previous photo',
                  icon: Icon(
                    forward ? Icons.chevron_right : Icons.chevron_left,
                    size: 28,
                  ),
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(48),
                    backgroundColor: AppColors.panel.withValues(alpha: 0.9),
                    foregroundColor: AppColors.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How far the photo is zoomed in, and whether the next one will be too.
class _ZoomStatus extends StatelessWidget {
  const _ZoomStatus({required this.zoom, required this.compact});

  final StageZoom zoom;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: zoom,
      builder: (context, _) {
        final hold = zoom.hold;
        if (!zoom.zoomed && !hold) return const SizedBox.shrink();
        final color = hold ? AppColors.onBright : AppColors.ink;
        final percent = zoom.percent;
        return Align(
          alignment: Alignment.topRight,
          child: _StageChip(
            color: hold ? AppColors.sun : null,
            padding: EdgeInsets.zero,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (percent != null && zoom.zoomed)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(
                      '$percent%',
                      style: DataText.medium.copyWith(color: color),
                    ),
                  ),
                Flexible(
                  child: MergeSemantics(
                    child: Tooltip(
                      message: hold
                          ? 'Let the next photo open in full again'
                          : 'Show the next photos at this zoom and position',
                      child: TextButton.icon(
                        onPressed: () => zoom.hold = !hold,
                        style: TextButton.styleFrom(foregroundColor: color),
                        icon: Icon(
                          hold ? Icons.lock_outline : Icons.lock_open,
                          size: 16,
                        ),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: _TextIfItFits(
                                hold ? 'Zoom held' : 'Hold zoom',
                              ),
                            ),
                            if (!compact) ...const [
                              SizedBox(width: 8),
                              KeyCap('L'),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Text that is left out where there is no room for all of it. A screen reader
/// says it all the same.
class _TextIfItFits extends StatelessWidget {
  const _TextIfItFits(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    var style = DefaultTextStyle.of(context).style;
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final width = TextPainter.computeWidth(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    return LayoutBuilder(
      builder: (context, constraints) => width <= constraints.maxWidth
          ? Text(text)
          : Semantics(label: text),
    );
  }
}

/// A small note over the photo.
class _StageChip extends StatelessWidget {
  const _StageChip({
    required this.child,
    this.color,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  });

  final Widget child;
  final Color? color;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Material(
        color: color ?? AppColors.panel.withValues(alpha: 0.92),
        borderRadius: const BorderRadius.all(AppRadius.control),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
