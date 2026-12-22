import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../state/preview_cache.dart';
import '../theme.dart';
import 'decision_look.dart';

/// A small print of a photo, uncropped, with its decision on it. As large as
/// its shape allows in the space there is.
class Thumbnail extends StatelessWidget {
  const Thumbnail({
    super.key,
    required this.photo,
    required this.flag,
    required this.current,
    this.extent = 256,
  });

  final PhotoPair photo;
  final CullFlag flag;

  /// Whether this is the photo being looked at.
  final bool current;

  /// See [PhotoThumbnail.extent].
  final int extent;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: current
            ? Border.all(
                color: AppColors.accent,
                width: 2.5,
                strokeAlign: BorderSide.strokeAlignOutside,
              )
            : null,
      ),
      child: Stack(
        children: [
          Image(
            image: PhotoThumbnail(photo, extent: extent),
            // Out of the way, but still good enough to change one's mind.
            opacity: flag == CullFlag.skip
                ? const AlwaysStoppedAnimation(0.4)
                : null,
            excludeFromSemantics: true,
            frameBuilder: (_, image, frame, _) =>
                frame == null ? const _Blank() : image,
            errorBuilder: (_, _, _) => const _Blank(
              child: Icon(
                Icons.image_not_supported_outlined,
                size: 20,
                color: AppColors.inkFaint,
              ),
            ),
          ),
          Positioned(left: 4, bottom: 4, child: DecisionMark(flag)),
        ],
      ),
    );
  }
}

/// Holds the place of a photo in the most common shape.
class _Blank extends StatelessWidget {
  const _Blank({this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 3 / 2,
        child: ColoredBox(color: AppColors.panel, child: child),
      );
}
