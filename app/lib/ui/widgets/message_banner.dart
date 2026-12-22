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

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (tone) {
      MessageTone.info => (Icons.info_outline, AppColors.accent),
      MessageTone.attention => (Icons.warning_amber_rounded, AppColors.sun),
      MessageTone.problem => (Icons.error, AppColors.sun),
    };
    // Beside a button, a phone leaves the message a few words per line.
    final isCompact = MediaQuery.sizeOf(context).width < compactWidth;

    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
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
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      message,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  if (isCompact) ?action,
                ],
              ),
            ),
            if (action != null && !isCompact) ...[
              const SizedBox(width: 8),
              action!,
            ],
            if (onDismiss != null)
              IconButton(
                onPressed: onDismiss,
                tooltip: 'Dismiss',
                icon: const Icon(Icons.close, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}
