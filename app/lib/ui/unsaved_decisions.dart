import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../state/cull_controller.dart';
import 'widgets/app_dialog.dart';

/// Tries to save the last decisions made in Review, and asks before they are
/// given up. Returns false when the person would rather keep them.
Future<bool> mayGiveUpDecisions(BuildContext context, WidgetRef ref) async {
  final saved = await ref
      .read(cullControllerProvider.notifier)
      .finishSaving()
      // Nobody should have to wait for a drive that does not answer.
      .timeout(const Duration(seconds: 3), onTimeout: () => false);
  if (saved) return true;
  if (!context.mounted) return false;
  final folder = p.basename(ref.read(cullControllerProvider).dir!.path);
  final givenUp = await showAppDialog<bool>(
    context,
    (context) => AlertDialog(
      scrollable: true,
      title: const Text('Give up your latest decisions?'),
      content: Text('They could not be saved in $folder and will be lost.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Give them up'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Stay here'),
        ),
      ],
    ),
  );
  return givenUp ?? false;
}
