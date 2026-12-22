import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../services/folder_access_service.dart';
import '../../services/prefs_service.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';

/// The ways to another folder, and back into the open one.
class FolderActions {
  const FolderActions({
    required this.open,
    required this.pick,
    required this.readAgain,
  });

  final ValueChanged<String> open;
  final VoidCallback pick;
  final VoidCallback readAgain;
}

/// The name of the open folder, with everything about folders behind it.
class FolderMenu extends ConsumerWidget {
  const FolderMenu(this.actions, {super.key});

  final FolderActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = ref.watch(cullControllerProvider.select((s) => s.dir!.path));
    return Semantics(
      container: true,
      button: true,
      child: PopupMenuButton<VoidCallback>(
        tooltip: path,
        position: PopupMenuPosition.under,
        constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
        onSelected: (action) => action(),
        itemBuilder: (context) => _items(context, ref, path),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.only(left: 8, right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    p.basename(path),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const Icon(Icons.arrow_drop_down, color: AppColors.inkMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<PopupMenuEntry<VoidCallback>> _items(
    BuildContext context,
    WidgetRef ref,
    String path,
  ) {
    final access = ref.read(folderAccessProvider);
    final others = otherRecentFolders(ref.read(prefsServiceProvider), path);
    final messenger = ScaffoldMessenger.of(context);

    PopupMenuItem<VoidCallback> item(
      IconData icon,
      Widget label,
      VoidCallback action,
    ) =>
        PopupMenuItem(
          value: action,
          labelTextStyle:
              WidgetStatePropertyAll(Theme.of(context).textTheme.bodyMedium),
          child: Row(
            children: [
              Icon(icon, size: 20, color: AppColors.inkMuted),
              const SizedBox(width: 12),
              Expanded(child: label),
            ],
          ),
        );

    return [
      for (final folder in others)
        item(Icons.history, FolderLabel(folder), () => actions.open(folder)),
      if (others.isNotEmpty) const PopupMenuDivider(),
      item(
        Icons.folder_open,
        const Text('Open another folder'),
        actions.pick,
      ),
      if (access.canReveal)
        item(
          Icons.open_in_new,
          Text('Show in ${access.fileManagerName}'),
          () => revealFolder(access, messenger, path),
        ),
      item(
        Icons.refresh,
        const Text('Read the folder again'),
        actions.readAgain,
      ),
    ];
  }
}

/// The folders reviewed before [path], newest first.
List<String> otherRecentFolders(PrefsService prefs, String? path) => [
      for (final folder in prefs.recentCullDirs)
        if (folder != path) folder,
    ];

/// Shows [path] in the file manager, or says that it can't.
Future<void> revealFolder(
  FolderAccessService access,
  ScaffoldMessengerState messenger,
  String path,
) async {
  if (await access.reveal(path)) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        'The ${access.fileManagerName} could not be opened. '
        'The folder is at $path',
      ),
    ),
  );
}

/// A folder's name and, more quietly, where it is. Memory cards tend to hold
/// folders of the same name.
class FolderLabel extends StatelessWidget {
  const FolderLabel(this.path, {super.key});

  final String path;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          p.basename(path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.bodyMedium,
        ),
        Text(
          p.dirname(path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
        ),
      ],
    );
  }
}
