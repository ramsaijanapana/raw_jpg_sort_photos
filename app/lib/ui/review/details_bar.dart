import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';
import '../widgets/key_cap.dart';
import 'decision_look.dart';
import 'photo_name.dart';
import 'review_state.dart';
import 'top_bar.dart';

/// What the camera wrote about the current photo, and the decision to make.
class DetailsBar extends StatelessWidget {
  const DetailsBar({super.key, required this.compact});

  /// Puts the buttons on a row of their own, large and in reach of the thumb.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Column(
          children: [
            SizedBox(height: 44, child: _Details(compact: true)),
            SizedBox(
              height: 56,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _DecisionButton(CullFlag.skip, large: true)),
                  SizedBox(width: 8),
                  _UndoButton(large: true),
                  SizedBox(width: 8),
                  Expanded(child: _DecisionButton(CullFlag.keep, large: true)),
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
          _UndoButton(),
          SizedBox(width: 8),
          _DecisionButton(CullFlag.skip),
          SizedBox(width: 8),
          _DecisionButton(CullFlag.keep),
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
            child: PhotoName(photo.id),
          ),
          if (toggle) const SourceToggle() else const SizedBox(width: 16),
          Expanded(child: _Facts(photo, showFiles: !toggle)),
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
/// it. What does not fit on the line is left out from the end.
class _Facts extends ConsumerWidget {
  const _Facts(this.photo, {required this.showFiles});

  final PhotoPair photo;
  final bool showFiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exif = ref.watch(showExposureProvider)
        ? ref.watch(exifProvider(photo.primary.path)).value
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
    final style = DataText.medium.copyWith(color: AppColors.inkMuted);
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(style.fontSize!) *
          style.height!,
      // Whatever does not fit wraps to a second line, which is cut off.
      child: Wrap(
        spacing: 16,
        clipBehavior: Clip.hardEdge,
        children: [
          for (final fact in facts)
            if (fact != null && fact.isNotEmpty)
              Text(
                fact,
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        ],
      ),
    );
  }
}

/// Keeps or skips the current photo. Filled while that is its decision.
class _DecisionButton extends ConsumerWidget {
  const _DecisionButton(this.flag, {this.large = false});

  final CullFlag flag;
  final bool large;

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
            // Fading between dark and light text would leave the label
            // unreadable for as long as the decision is shown.
            animationDuration: Duration.zero,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                flag.icon,
                size: large ? 24 : 20,
                color: chosen ? foreground : flag.color,
              ),
              const SizedBox(width: 6),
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
    );
  }
}

class _UndoButton extends ConsumerWidget {
  const _UndoButton({this.large = false});

  final bool large;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final possible = ref.watch(cullControllerProvider.select((s) => s.canUndo));
    final onPressed = possible
        ? () => ref.read(cullControllerProvider.notifier).undo()
        : null;
    if (large) {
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
