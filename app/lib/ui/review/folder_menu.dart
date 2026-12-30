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
  const FolderMenu(this.actions, {super.key, this.narrow = false});

  final FolderActions actions;

  /// Gives the name a second line where there is little width.
  final bool narrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = ref.watch(cullControllerProvider.select((s) => s.dir!.path));
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      child: PopupMenuButton<void>(
        tooltip: path,
        position: PopupMenuPosition.under,
        constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
        itemBuilder: (context) => _items(context, ref, path),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: narrow
                ? const EdgeInsets.only(left: 4)
                : const EdgeInsets.only(left: 8, right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  fit: narrow ? FlexFit.tight : FlexFit.loose,
                  child: Text(
                    p.basename(path),
                    maxLines: narrow ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: narrow ? text.titleSmall : text.titleMedium,
                  ),
                ),
                Icon(
                  Icons.arrow_drop_down,
                  size: narrow ? 20 : 24,
                  color: AppColors.inkMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<PopupMenuEntry<void>> _items(
    BuildContext context,
    WidgetRef ref,
    String path,
  ) {
    final access = ref.read(folderAccessProvider);
    final others = otherRecentFolders(ref.read(prefsServiceProvider), path);
    final messenger = ScaffoldMessenger.of(context);

    PopupMenuItem<void> item(
      IconData icon,
      Widget label,
      VoidCallback action,
    ) =>
        PopupMenuItem(
          // The menu itself would not tell a button that is gone, which it can
          // be once the phone has been turned.
          onTap: action,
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
