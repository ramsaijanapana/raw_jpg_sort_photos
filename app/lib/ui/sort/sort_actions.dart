import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/folder_access_service.dart';
import '../../state/cull_controller.dart';
import '../../state/shell_controller.dart';
import '../../state/sort_controller.dart';
import '../theme.dart';
import 'sort_progress.dart';
import 'sort_status.dart';
import 'sort_words.dart';

/// The one thing to do next, or how far it has come.
class MainAction extends ConsumerWidget {
  const MainAction(this.status, {super.key, this.withUndo = false});

  final SortStatus status;

  /// Puts Undo beside the button where [NextSteps] are out of reach.
  final bool withUndo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(sortControllerProvider.notifier);
    final state = status.state;
    if (state.busy) {
      return SortProgressView(
        onStop: state.phase == SortPhase.sorting ? controller.cancel : null,
      );
    }

    final hasUndo = withUndo && (status.result?.canUndo ?? false);
    return Row(
      children: [
        if (hasUndo) ...[
          OutlinedButton(
            style: _large,
            onPressed: controller.undo,
            child: const Text('Undo'),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(child: _button(ref, controller)),
      ],
    );
  }

  Widget _button(WidgetRef ref, SortController controller) {
    final (label, onPressed) = _main(ref, controller);
    return FilledButton(
      style: _large,
      onPressed: onPressed,
      child: Text(label, textAlign: TextAlign.center),
    );
  }

  (String, VoidCallback?) _main(WidgetRef ref, SortController controller) {
    final result = status.result;
    if (result != null && !result.isComplete) {
      return (status.carryOnLabel, controller.start);
    }
    if (status.canReview) {
      return ('Review these photos', () => _review(ref, status.output));
    }
    if (status.isSettled) {
      return ('Sort another folder', controller.startOver);
    }
    if (status.isUnreadable) {
      // Reading the folder again forgets the other folder, which would turn
      // copying into moving behind the person's back.
      return status.state.outputPath == null
          ? ('Try again', () => controller.setInput(status.input))
          : ('Choose another folder', controller.pickInput);
    }
    final plan = status.plan;
    final isReady = plan != null && !plan.isEmpty && !status.state.planning;
    return (status.actionLabel, isReady ? controller.start : null);
  }

  /// As tall as a finger needs, on a desktop too.
  static final _large = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
    visualDensity: VisualDensity.standard,
  );
}

/// What else can be done once a folder is sorted.
class NextSteps extends ConsumerWidget {
  const NextSteps(this.status, {super.key, this.withUndo = true});

  final SortStatus status;

  /// False where [MainAction] has it.
  final bool withUndo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(sortControllerProvider.notifier);
    final access = ref.read(folderAccessProvider);
    final result = status.result;
    final moves = result?.moves.length ?? 0;
    final endedEarly = !(result?.isComplete ?? true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (status.canReview && endedEarly)
          _StepTile(
            icon: Icons.photo_library_outlined,
            title: 'Review these photos',
            onTap: () => _review(ref, status.output),
          ),
        if (withUndo && (result?.canUndo ?? false))
          _StepTile(
            icon: Icons.undo,
            title: 'Undo',
            detail: 'Puts ${files(moves)} back where '
                '${moves == 1 ? 'it was' : 'they were'}.',
            onTap: controller.undo,
          ),
        if (access.canReveal)
          _StepTile(
            icon: Icons.folder_open,
            title: 'Show in ${access.fileManagerName}',
            onTap: () => _reveal(context, access, status.output),
          ),
        if (status.canReview || endedEarly)
          _StepTile(
            icon: Icons.create_new_folder_outlined,
            title: 'Sort another folder',
            onTap: controller.startOver,
          ),
      ],
    );
  }

  static Future<void> _reveal(
    BuildContext context,
    FolderAccessService access,
    String path,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    if (await access.reveal(path)) return;
    messenger.showSnackBar(
      SnackBar(content: Text('The folder could not be shown. It is at $path.')),
    );
  }
}

/// Hands the sorted folder over to the other screen.
void _review(WidgetRef ref, String path) {
  unawaited(ref.read(cullControllerProvider.notifier).openFolder(path));
  ref.read(shellTabProvider.notifier).show(ShellTab.review);
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.detail,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListTile(
      onTap: onTap,
      visualDensity: VisualDensity.standard,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      minTileHeight: 44,
      minVerticalPadding: 12,
      minLeadingWidth: 20,
      horizontalTitleGap: 10,
      titleAlignment: ListTileTitleAlignment.top,
      // Level with the first line, however many there are.
      leading: SizedBox(
        height: MediaQuery.textScalerOf(context).scale(20),
        child: Icon(icon, size: 20, color: AppColors.inkMuted),
      ),
      title: Text(title, style: text.titleSmall),
      subtitle: detail == null
          ? null
          : Text(
              detail!,
              style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
            ),
    );
  }
}
