import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../services/prefs_service.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';
import 'folder_menu.dart';

/// Shown while there is no photo to look at: the way to the last folder, to a
/// recent one, or to any other.
class StartView extends ConsumerWidget {
  const StartView(this.actions, {super.key});

  final FolderActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:open, :loading) = ref.watch(
      cullControllerProvider
          .select((s) => (open: s.dir?.path, loading: s.loading)),
    );
    if (loading) return const _Reading();

    final prefs = ref.watch(prefsServiceProvider);
    final last = open == null ? prefs.lastCullDirIfExists : null;
    final recent = otherRecentFolders(prefs, open ?? last);
    final text = Theme.of(context).textTheme;

    final (title, explanation) = open != null
        ? (
            'No photos in ${p.basename(open)}',
            'Review shows the RAW files and JPGs that are directly in a '
                'folder, or in the RAW and JPG folders inside it.',
          )
        : last != null
            ? ('Pick up where you left off', null)
            : (
                'Open a folder to start reviewing',
                'Go through the photos one by one and decide which to keep. '
                    'Your decisions are saved in the folder as you go.',
              );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: text.headlineSmall),
              ),
              if (explanation != null) ...[
                const SizedBox(height: 8),
                Text(
                  explanation,
                  style: text.bodyMedium?.copyWith(color: AppColors.inkMuted),
                ),
              ],
              const SizedBox(height: 20),
              if (last != null) ...[
                FilledButton(
                  onPressed: () => actions.open(last),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.all(16),
                  ),
                  child: Column(
                    children: [
                      Text(
                        'Resume ${p.basename(last)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      // Memory cards tend to hold folders of the same name.
                      Text(
                        p.dirname(last),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            text.bodySmall?.copyWith(color: AppColors.onBright),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: actions.pick,
                  child: const Text('Open another folder'),
                ),
              ] else
                FilledButton.icon(
                  onPressed: actions.pick,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    visualDensity: VisualDensity.standard,
                  ),
                  icon: const Icon(Icons.folder_open, size: 20),
                  label: Text(
                    open == null ? 'Open a folder' : 'Open another folder',
                  ),
                ),
              if (open != null) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: actions.readAgain,
                  child: const Text('Read the folder again'),
                ),
              ],
              if (_canDrop) ...[
                const SizedBox(height: 12),
                Text(
                  'Or drop a folder on this window.',
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
                ),
              ],
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 32),
                Text('Recent folders', style: text.titleSmall),
                const SizedBox(height: 8),
                for (final folder in recent) ...[
                  const Divider(),
                  Semantics(
                    container: true,
                    button: true,
                    child: InkWell(
                      onTap: () => actions.open(folder),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Expanded(child: FolderLabel(folder)),
                            const SizedBox(width: 12),
                            const Icon(
                              Icons.chevron_right,
                              color: AppColors.inkFaint,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const Divider(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static final bool _canDrop =
      !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);
}

/// Shown while the first folder is being read.
class _Reading extends StatelessWidget {
  const _Reading();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        liveRegion: true,
        child: SizedBox(
          width: 220,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Reading the folder',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }
}
