import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/sort_controller.dart';
import '../theme.dart';
import '../widgets/middle_ellipsis.dart';
import 'sort_status.dart';
import 'sort_words.dart';

/// Where the photos go, and whatever else has to be decided for this folder.
class SortChoices extends ConsumerWidget {
  const SortChoices(this.status, {super.key});

  final SortStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(sortControllerProvider.notifier);
    final plan = status.plan;
    final enabled = !status.state.busy &&
        // Where the copies go may be all that is wrong.
        !(status.isUnusable && status.moves) &&
        !(plan?.isEmpty ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DestinationChoice(
          moves: status.moves,
          output: status.state.outputPath,
          enabled: enabled,
          onSameFolder: controller.clearOutput,
          onOtherFolder: controller.pickOutput,
        ),
        if (plan != null && plan.nameClashes > 0) ...[
          const SizedBox(height: 24),
          NameClashChoice(
            count: plan.nameClashes,
            policy: status.state.onConflict,
            enabled: enabled,
            onSelected: controller.setOnConflict,
          ),
        ],
        if (plan != null && plan.sidecarCount > 0) ...[
          const SizedBox(height: 16),
          SidecarChoice(
            count: plan.sidecarCount,
            included: status.state.includeSidecars,
            enabled: enabled,
            onChanged: controller.setIncludeSidecars,
          ),
        ],
      ],
    );
  }
}

/// The folder being sorted, by name and by place.
class FolderHeader extends StatelessWidget {
  const FolderHeader({super.key, required this.path, this.onChange});

  final String path;

  /// Leaves out the way to change the folder when null.
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      // Keeps what is below in its place when the button goes.
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: FolderLabel(
              path: path,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if (onChange != null) ...[
            const SizedBox(width: 12),
            _ChangeButton(what: 'Choose another folder', onPressed: onChange),
          ],
        ],
      ),
    );
  }
}

/// A folder's name with its place below, both on one line each.
class FolderLabel extends StatelessWidget {
  const FolderLabel({super.key, required this.path, this.style});

  final String path;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MiddleEllipsis(nameOf(path), style: style ?? DataText.medium),
        const SizedBox(height: 2),
        MiddleEllipsis(
          path,
          style: DataText.small.copyWith(color: AppColors.inkFaint),
        ),
      ],
    );
  }
}

class _ChangeButton extends StatelessWidget {
  const _ChangeButton({required this.what, required this.onPressed});

  /// Says what "Change" would change.
  final String what;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: what,
        child: OutlinedButton(onPressed: onPressed, child: const Text('Change')),
      );
}

enum _Destination { sameFolder, otherFolder }

/// Whether the photos stay in their folder or are copied to another one, and
/// what that means for them.
class DestinationChoice extends StatelessWidget {
  const DestinationChoice({
    super.key,
    required this.moves,
    required this.output,
    required this.onSameFolder,
    required this.onOtherFolder,
    required this.enabled,
  });

  /// True when the photos will be moved within their folder.
  final bool moves;

  /// The other folder. Only looked at when the photos are not [moves].
  final String? output;
  final VoidCallback onSameFolder;

  /// Lets the person pick the other folder.
  final VoidCallback onOtherFolder;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return OptionGroup<_Destination>(
      title: 'Where the photos go',
      selected: moves ? _Destination.sameFolder : _Destination.otherFolder,
      enabled: enabled,
      onSelected: (destination) => switch (destination) {
        _Destination.sameFolder => onSameFolder(),
        _Destination.otherFolder => onOtherFolder(),
      },
      options: [
        const Option(
          value: _Destination.sameFolder,
          title: 'In this folder',
          detail: 'Moves them into RAW and JPG subfolders. You can undo this.',
        ),
        Option(
          value: _Destination.otherFolder,
          title: 'In another folder',
          detail: 'Copies them and leaves the originals alone.',
          more: moves || output == null
              ? null
              : Row(
                  children: [
                    Expanded(child: FolderLabel(path: output!)),
                    const SizedBox(width: 12),
                    _ChangeButton(
                      what: 'Choose where the copies go',
                      onPressed: enabled ? onOtherFolder : null,
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// What to do about photos whose name is already taken. Shown only when there
/// are any.
class NameClashChoice extends StatelessWidget {
  const NameClashChoice({
    super.key,
    required this.count,
    required this.policy,
    required this.onSelected,
    required this.enabled,
  });

  final int count;
  final ConflictPolicy policy;
  final ValueChanged<ConflictPolicy> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return OptionGroup<ConflictPolicy>(
      title: count == 1
          ? '1 name is already taken'
          : '${formatCount(count)} names are already taken',
      detail: 'Nothing is ever overwritten.',
      selected: policy,
      enabled: enabled,
      onSelected: onSelected,
      options: [
        Option(
          value: ConflictPolicy.skip,
          title: count == 1
              ? 'Leave that photo where it is'
              : 'Leave those photos where they are',
        ),
        const Option(
          value: ConflictPolicy.keepBoth,
          title: 'Keep both and number the new one',
          detail: 'For example DSC04207 (1).ARW. The very same photo is never '
              'added twice.',
        ),
      ],
    );
  }
}

/// Whether edits made elsewhere travel with their photos. Shown only when
/// there are any.
class SidecarChoice extends StatelessWidget {
  const SidecarChoice({
    super.key,
    required this.count,
    required this.included,
    required this.onChanged,
    required this.enabled,
  });

  final int count;
  final bool included;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _OptionTheme(
      enabled: enabled,
      child: CheckboxListTile(
        value: included,
        onChanged: enabled ? (value) => onChanged(value!) : null,
        title: Text('Take ${countOf(count, 'XMP edit')} along'),
        subtitle: Text(
          count == 1
              ? 'The edit stays next to its photo.'
              : 'The edits stay next to their photos.',
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Options
// ---------------------------------------------------------------------------

/// Sizes radio buttons and checkboxes so that their mark sits on the first
/// line of their text and lines up with the headings above.
class _OptionTheme extends StatelessWidget {
  const _OptionTheme({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  static const _markDensity = VisualDensity(horizontal: -4, vertical: -4);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedOpacity(
      opacity: enabled ? 1 : 0.5,
      duration: motionOf(context),
      child: Theme(
        data: theme.copyWith(
          visualDensity: VisualDensity.standard,
          radioTheme: theme.radioTheme.copyWith(visualDensity: _markDensity),
          checkboxTheme:
              theme.checkboxTheme.copyWith(visualDensity: _markDensity),
          listTileTheme: theme.listTileTheme.copyWith(
            // The tiles reach beyond the text around them, which leaves room
            // for their hover and focus colors.
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            horizontalTitleGap: 8,
            minLeadingWidth: 24,
            minVerticalPadding: 11,
            minTileHeight: 44,
            titleAlignment: ListTileTitleAlignment.top,
            controlAffinity: ListTileControlAffinity.leading,
            titleTextStyle: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w500),
            subtitleTextStyle: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.inkMuted),
          ),
        ),
        // When they are locked one by one, the keyboard only goes from one
        // option to the next, and an arrow key then finds none to choose.
        child: ExcludeFocus(excluding: !enabled, child: child),
      ),
    );
  }
}

class Option<T> {
  const Option({
    required this.value,
    required this.title,
    this.detail,
    this.more,
  });

  final T value;
  final String title;

  /// What choosing it means.
  final String? detail;

  /// Shown below, for example what was chosen.
  final Widget? more;
}

/// A question with its possible answers, of which one is always chosen.
class OptionGroup<T extends Object> extends StatelessWidget {
  const OptionGroup({
    super.key,
    required this.title,
    this.detail,
    required this.options,
    required this.selected,
    required this.onSelected,
    required this.enabled,
  });

  final String title;
  final String? detail;
  final List<Option<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return _OptionTheme(
      enabled: enabled,
      child: RadioGroup<T>(
        groupValue: selected,
        onChanged: (value) => onSelected(value!),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: text.titleMedium),
                  ),
                  if (detail != null)
                    Text(
                      detail!,
                      style:
                          text.bodySmall?.copyWith(color: AppColors.inkMuted),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            for (final option in options) ...[
              RadioListTile<T>(
                value: option.value,
                enabled: enabled,
                title: Text(option.title),
                subtitle: option.detail == null ? null : Text(option.detail!),
              ),
              if (option.more != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(38, 4, 8, 8),
                  child: option.more,
                ),
            ],
          ],
        ),
      ),
    );
  }
}
