import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';
import '../widgets/key_cap.dart';
import '../widgets/middle_ellipsis.dart';
import 'decision_look.dart';
import 'review_state.dart';
import 'top_bar.dart';

/// What the camera wrote about the current photo, and the decision to make.
class DetailsBar extends StatelessWidget {
  const DetailsBar({
    super.key,
    required this.compact,
    this.buttonsOnly = false,
  });

  /// Puts the buttons on a row of their own, large and in reach of the thumb.
  final bool compact;

  /// Leaves out the row above them, for where there is little height.
  final bool buttonsOnly;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Column(
          children: [
            if (!buttonsOnly)
              SizedBox(
                height: math.max(44, PhotoFacts.lineHeightOf(context)),
                child: const _Details(compact: true),
              )
            else
              const SizedBox(height: 8),
            const SizedBox(
              height: 56,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: DecisionButton(CullFlag.skip, thumb: Axis.horizontal),
                  ),
                  SizedBox(width: 8),
                  UndoButton(thumb: true),
                  SizedBox(width: 8),
                  Expanded(
                    child: DecisionButton(CullFlag.keep, thumb: Axis.horizontal),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(child: _Details(compact: false)),
          SizedBox(width: 16),
          UndoButton(),
          SizedBox(width: 8),
          DecisionButton(CullFlag.skip),
          SizedBox(width: 8),
          DecisionButton(CullFlag.keep),
        ],
      ),
    );
  }
}

/// Name, files and exposure of the current photo on one line.
class _Details extends ConsumerWidget {
  const _Details({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo =
        ref.watch(cullControllerProvider.select((s) => s.currentPair));
    final single = ref.watch(
      cullControllerProvider.select((s) => s.layout == ReviewLayout.single),
    );
    if (photo == null) return const SizedBox.shrink();
    final toggle = compact && single && photo.isPair;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.6),
            // Unlike the stem, the id also tells apart two photos of one name.
            child: MiddleEllipsis(photo.id, style: DataText.medium),
          ),
          if (toggle) const SourceToggle() else const SizedBox(width: 16),
          Expanded(child: PhotoFacts(photo, showFiles: !toggle)),
        ],
      ),
    );
  }
}

/// `ARW + JPG`, or `JPG only`.
String filesOf(PhotoPair photo) {
  String kind(String path) =>
      p.extension(path).replaceFirst('.', '').toUpperCase();
  return photo.isPair
      ? '${kind(photo.raw!.path)} + ${kind(photo.jpg!.path)}'
      : '${kind(photo.primary.path)} only';
}

/// The files of a photo and its exposure, in the order a photographer reads
/// it. What does not fit on the [lines] is left out from the end.
class PhotoFacts extends ConsumerWidget {
  const PhotoFacts(
    this.photo, {
    super.key,
    required this.showFiles,
    this.lines = 1,
  });

  final PhotoPair photo;
  final bool showFiles;
  final int lines;

  static const _style = DataText.medium;

  static double lineHeightOf(BuildContext context) =>
      lineHeightIn(context, _style);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Without what is there while it loads again: that belongs to a photo of
    // the same name in the folder before.
    final exif = ref.watch(showExposureProvider)
        ? ref.watch(exifProvider(photo.primary.path)).unwrapPrevious().value
        : null;
    final facts = [
      if (showFiles) filesOf(photo),
      exif?.shutter,
      exif?.aperture,
      exif?.iso,
      exif?.focal,
      exif?.bias,
      exif?.camera,
      exif?.lens,
    ];
    return SizedBox(
      height: lines * lineHeightOf(context),
      // Whatever does not fit wraps to one more line, which is cut off.
      child: Wrap(
        spacing: lines == 1 ? 16 : 10,
        clipBehavior: Clip.hardEdge,
        children: [
          for (final fact in facts)
            if (fact != null && fact.isNotEmpty)
              Text(
                fact,
                style: _style.copyWith(color: AppColors.inkMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        ],
      ),
    );
  }
}

/// Keeps or skips the current photo. Filled while that is its decision.
class DecisionButton extends ConsumerWidget {
  const DecisionButton(this.flag, {super.key, this.thumb});

  final CullFlag flag;

  /// Makes the button large enough to hit without looking, with its word
  /// beside or below the icon. Null for a mouse, with the key on the button.
  final Axis? thumb;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keep = flag == CullFlag.keep;
    final chosen = ref.watch(
      cullControllerProvider.select((s) {
        final photo = s.currentPair;
        return photo != null && s.flagOf(photo) == flag;
      }),
    );
    final foreground = chosen ? AppColors.onBright : AppColors.ink;
    final large = thumb != null;
    return MergeSemantics(
      child: Semantics(
        selected: chosen,
        child: FilledButton(
          onPressed: () {
            final controller = ref.read(cullControllerProvider.notifier);
            keep ? controller.keep() : controller.skip();
          },
          style: FilledButton.styleFrom(
            backgroundColor: chosen ? flag.color : AppColors.raised,
            foregroundColor: foreground,
            padding: EdgeInsets.symmetric(horizontal: large ? 8 : 12),
            minimumSize:
                thumb == Axis.vertical ? const Size.fromHeight(96) : null,
            // Fading between dark and light text would leave the label
            // unreadable for as long as the decision is shown.
            animationDuration: Duration.zero,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Flex(
              direction: thumb ?? Axis.horizontal,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  flag.icon,
                  size: large ? 24 : 20,
                  color: chosen ? foreground : flag.color,
                ),
                const SizedBox.square(dimension: 6),
                Text(
                  keep ? 'Keep' : 'Skip',
                  style: large ? const TextStyle(fontSize: 16) : null,
                ),
                if (!large) ...[
                  const SizedBox(width: 10),
                  KeyCap(keep ? 'K' : 'X'),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class UndoButton extends ConsumerWidget {
  const UndoButton({super.key, this.thumb = false});

  /// See [DecisionButton.thumb].
  final bool thumb;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final possible = ref.watch(cullControllerProvider.select((s) => s.canUndo));
    final onPressed = possible
        ? () => ref.read(cullControllerProvider.notifier).undo()
        : null;
    if (thumb) {
      return IconButton(
        onPressed: onPressed,
        tooltip: 'Undo the last decision',
        icon: const Icon(Icons.undo),
        style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
      );
    }
    return MergeSemantics(
      child: Tooltip(
        message: 'Undo the last decision',
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.ink,
            disabledForegroundColor: AppColors.inkFaint,
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [Text('Undo'), SizedBox(width: 10), KeyCap('Z')],
          ),
        ),
      ),
    );
  }
}
