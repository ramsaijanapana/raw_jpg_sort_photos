import 'package:flutter/material.dart';

import '../theme.dart';

enum MessageTone { info, attention, problem }

/// A message in the flow of a screen: what happened and, if there is one, the
/// next step.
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
      MessageTone.problem => (Icons.error_outline, AppColors.skip),
    };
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
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
            if (action != null) ...[const SizedBox(width: 8), action!],
            if (onDismiss != null)
              IconButton(
                onPressed: onDismiss,
                tooltip: 'Dismiss',
                icon: const Icon(Icons.close, size: 18),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
      ),
    );
  }
}
