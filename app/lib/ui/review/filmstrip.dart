import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import 'decision_look.dart';
import 'review_state.dart';
import 'thumbnail.dart';

/// The photos that pass the filter, side by side around the current one.
class Filmstrip extends ConsumerStatefulWidget {
  const Filmstrip({super.key, required this.compact});

  final bool compact;

  @override
  ConsumerState<Filmstrip> createState() => _FilmstripState();
}

class _FilmstripState extends ConsumerState<Filmstrip> {
  static const _margin = 12.0;

  ScrollController? _controller;
  double _viewport = 0;

  /// All frames are equally wide, so that any of thousands can be scrolled to
  /// without measuring the ones before it.
  double get _frame => widget.compact ? 76 : 100;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      cullControllerProvider.select((s) => s.index),
      (_, _) => _follow(),
    );
    // The length of the strip changes with the next frame.
    ref.listenManual(
      visiblePhotosProvider,
      (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => _follow()),
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  /// Where to scroll for the current photo to be in the middle.
  double _offset() {
    final state = ref.read(cullControllerProvider);
    final photos = ref.read(visiblePhotosProvider);
    var position = photos.indexWhere((index) => index >= state.index);
    if (position < 0) position = photos.length - 1;
    final length = photos.length * _frame + 2 * _margin;
    final middle = _margin + (position + 0.5) * _frame;
    return (middle - _viewport / 2)
        .clamp(0.0, (length - _viewport).clamp(0.0, double.infinity));
  }

  void _follow() {
    final controller = _controller;
    if (!mounted || controller == null || !controller.hasClients) return;
    final target = _offset();
    final far = (target - controller.offset).abs() > 2 * _viewport;
    if (far || MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(target);
    } else {
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
  }

  /// Lets an ordinary mouse wheel move the strip, which only runs sideways.
  void _onWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dx != 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final position = _controller!.position;
      position.jumpTo(
        (position.pixels + event.scrollDelta.dy)
            .clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final photos = ref.watch(visiblePhotosProvider);
    final pairs = ref.watch(cullControllerProvider.select((s) => s.pairs));
    return SizedBox(
      height: widget.compact ? 60 : 76,
      child: Listener(
        onPointerSignal: _onWheel,
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth != _viewport) {
              _viewport = constraints.maxWidth;
              WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
            }
            return ListView.builder(
              controller: _controller ??=
                  ScrollController(initialScrollOffset: _offset()),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: _margin),
              itemExtent: _frame,
              itemCount: photos.length,
              itemBuilder: (context, i) => _Frame(photos[i], pairs[photos[i]]),
            );
          },
        ),
      ),
    );
  }
}

class _Frame extends ConsumerWidget {
  const _Frame(this.index, this.photo);

  final int index;
  final PhotoPair photo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flag =
        ref.watch(cullControllerProvider.select((s) => s.flagOf(photo)));
    final current =
        ref.watch(cullControllerProvider.select((s) => s.index == index));
    return Semantics(
      button: true,
      selected: current,
      label: '${photo.id}, ${flag.word}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => ref.read(cullControllerProvider.notifier).goto(index),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Center(
            child: Thumbnail(photo: photo, flag: flag, current: current),
          ),
        ),
      ),
    );
  }
}
