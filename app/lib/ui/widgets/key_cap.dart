import 'package:flutter/material.dart';

import '../theme.dart';

/// A keyboard key, drawn small enough to sit inside a button or a sentence.
///
/// Give arrows as an [icon]: the app's typeface has no arrow glyphs.
class KeyCap extends StatelessWidget {
  const KeyCap(this.label, {super.key}) : icon = null;
  const KeyCap.icon(this.icon, {super.key, required String semanticLabel})
      : label = semanticLabel;

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    // Take on the surrounding text color, so that the key reads equally well
    // on a dark panel and on a bright button.
    final color = DefaultTextStyle.of(context).style.color ?? AppColors.ink;
    final textScale = textScaleOf(context);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        height: 20 * textScale,
        constraints: BoxConstraints(minWidth: 20 * textScale),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          border: Border.all(color: color.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: icon == null
            ? Text(label, style: DataText.small.copyWith(color: color))
            : Icon(icon, size: 13 * textScale, color: color),
      ),
    );
  }
}
