import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

enum MessageTone { info, attention, problem }

/// A message in the flow of a screen: what happened and, if there is one, the
/// next step.
///
/// Attention and problem share a color, because red already means "skip", and
/// tell themselves apart by their icon.
class MessageBanner extends StatelessWidget {
  const MessageBanner({
    super.key,
    required this.message,
    this.tone = MessageTone.info,
    this.action,
    this.onDismiss,
  });

  final String message;
  final MessageTone tone;

  /// Usually a [TextButton].
  final Widget? action;
  final VoidCallback? onDismiss;

  /// The first line of the message, and everything that is next to it.
  static const _firstLine = 44.0;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (tone) {
      MessageTone.info => (Icons.info_outline, AppColors.accent),
      MessageTone.attention => (Icons.warning_amber_rounded, AppColors.sun),
      MessageTone.problem => (Icons.error, AppColors.sun),
    };
    // Beside a button, a phone leaves the message a few words per line.
    final isCompact = MediaQuery.sizeOf(context).width < compactWidth;
    final style = Theme.of(context).textTheme.bodyMedium!;

    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 2, 8, 2),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            color.withValues(alpha: 0.12),
            AppColors.panel,
          ),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: const BorderRadius.all(AppRadius.panel),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: _firstLine,
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: math.max(
                        0,
                        (_firstLine - lineHeightIn(context, style)) / 2,
                      ),
                    ),
                    child: Text(message, style: style),
                  ),
                  if (isCompact) ?action,
                ],
              ),
            ),
            if (action != null && !isCompact) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _firstLine),
                child: Center(widthFactor: 1, heightFactor: 1, child: action),
              ),
            ],
            if (onDismiss != null)
              SizedBox.square(
                dimension: _firstLine,
                child: IconButton(
                  onPressed: onDismiss,
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close, size: 18),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
