import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../counts.dart';
import '../theme.dart';
import 'decision_look.dart';
import 'folder_menu.dart';

/// Which folder is open, which of its photos are shown and how, and the way
/// out: exporting the kept ones.
class ReviewTopBar extends StatelessWidget {
  const ReviewTopBar({
    super.key,
    required this.compact,
    required this.low,
    required this.folderActions,
    required this.onExport,
    required this.onShortcuts,
  });

  final bool compact;

  /// Folds the filters of the [compact] bar away, to take up less height.
  final bool low;
  final FolderActions folderActions;
  final VoidCallback onExport;
  final VoidCallback onShortcuts;

  static const _height = 52.0;

  @override
  Widget build(BuildContext context) {
    final folder = FolderMenu(folderActions);
    if (compact) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: folder,
                  ),
                ),
                if (low) const Expanded(flex: 2, child: FilterMenu()),
                const LayoutToggle(),
                const SizedBox(width: 4),
                ConstrainedBox(
                  // Leaves some of a phone's width to the folder's name, also
                  // with large text.
                  constraints: BoxConstraints(
                    maxWidth:
                        MediaQuery.sizeOf(context).width * (low ? 0.25 : 0.42),
                  ),
                  child: ExportButton(onPressed: onExport, narrow: low),
                ),
              ],
            ),
          ),
          if (!low)
            Row(
              children: [
                for (final filter in CullFilter.values)
                  Expanded(child: _FilterTab(filter, compact: true)),
              ],
            ),
        ],
      );
    }

    final filters = SingleChildScrollView(
      // Only ever scrolls with very large text.
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final filter in CullFilter.values)
            _FilterTab(filter, compact: false),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final oneLine = constraints.maxWidth >= 960 * textScaleOf(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: _height),
              child: Padding(
                padding: const EdgeInsets.only(left: 8, right: 16),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: oneLine
                          ? _FolderAndFilters(folder: folder, filters: filters)
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: folder,
                            ),
                    ),
                    const SourceSwitch(),
                    const _LayoutSwitch(),
                    IconButton(
                      onPressed: onShortcuts,
                      tooltip: 'Keyboard shortcuts (?)',
                      icon: const Icon(Icons.keyboard_outlined, size: 20),
                    ),
                    ExportButton(onPressed: onExport),
                  ],
                ),
              ),
            ),
            if (!oneLine)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: SizedBox(height: 40, child: filters),
              ),
          ],
        );
      },
    );
  }
}

/// Puts [filters] next to [folder], whose name gives way first.
class _FolderAndFilters extends StatelessWidget {
  const _FolderAndFilters({required this.folder, required this.filters});

  final Widget folder;
  final Widget filters;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        spacing: 16,
        children: [
          Flexible(child: folder),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: ReviewTopBar._height,
              maxWidth: constraints.maxWidth - 136,
            ),
            child: filters,
          ),
        ],
      ),
    );
  }
}

extension on CullFilter {
  String get label => switch (this) {
        CullFilter.all => 'All',
        CullFilter.undecided => CullFlag.undecided.word,
        CullFilter.keep => CullFlag.keep.word,
        CullFilter.skip => CullFlag.skip.word,
      };
}

/// Shows only some of the photos, and says how many there are of them.
class _FilterTab extends ConsumerWidget {
  const _FilterTab(this.filter, {required this.compact});

  final CullFilter filter;

  /// Puts the count above the name, so that all four fit on a phone.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected =
        ref.watch(cullControllerProvider.select((s) => s.filter == filter));
    final count =
        ref.watch(cullControllerProvider.select((s) => s.countFor(filter)));
    final text = Theme.of(context).textTheme;
    final color = selected ? AppColors.ink : AppColors.inkMuted;
    final label = Text(
      filter.label,
      maxLines: 1,
      style:
          (compact ? text.labelSmall : text.labelLarge)?.copyWith(color: color),
    );
    final number =
        Text(formatCount(count), style: DataText.medium.copyWith(color: color));

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: '${filter.label}, ${countOf(count, 'photo')}',
      child: InkWell(
        onTap: () =>
            ref.read(cullControllerProvider.notifier).setFilter(filter),
        child: ExcludeSemantics(
          child: Container(
            constraints: BoxConstraints(minHeight: compact ? 48 : 0),
            padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: selected ? AppColors.accent : Colors.transparent,
                ),
              ),
            ),
            child: compact
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    // Rather a little smaller than cut off.
                    children: [
                      number,
                      FittedBox(fit: BoxFit.scaleDown, child: label),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [label, const SizedBox(width: 6), number],
                  ),
          ),
        ),
      ),
    );
  }
}

/// All the [_FilterTab]s in the room of one, for where there is little width.
class FilterMenu extends ConsumerWidget {
  const FilterMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:filter, :count) = ref.watch(
      cullControllerProvider
          .select((s) => (filter: s.filter, count: s.countFor(s.filter))),
    );
    final controller = ref.read(cullControllerProvider.notifier);
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      label: '${filter.label}, ${countOf(count, 'photo')}',
      child: PopupMenuButton<CullFilter>(
        tooltip: 'Choose which photos to show',
        position: PopupMenuPosition.under,
        initialValue: filter,
        itemBuilder: (context) => [
          for (final choice in CullFilter.values)
            PopupMenuItem(
              value: choice,
              // As in the folder menu, the button may be gone by then.
              onTap: () => controller.setFilter(choice),
              labelTextStyle: WidgetStatePropertyAll(
                text.bodyMedium?.copyWith(
                  color: choice == filter ? AppColors.accent : AppColors.ink,
                ),
              ),
              child: Row(
                spacing: 24,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(choice.label),
                  Text(
                    formatCount(
                      ref.read(cullControllerProvider).countFor(choice),
                    ),
                    style: DataText.medium,
                  ),
                ],
              ),
            ),
        ],
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(formatCount(count), style: DataText.medium),
                        Text(
                          filter.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.arrow_drop_down,
                    size: 20,
                    color: AppColors.inkMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LayoutSwitch extends ConsumerWidget {
  const _LayoutSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(cullControllerProvider.select((s) => s.layout));
    return SegmentedButton(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: ReviewLayout.single,
          icon: Icon(Icons.photo_outlined, size: 20),
          tooltip: 'One photo (G)',
        ),
        ButtonSegment(
          value: ReviewLayout.sheet,
          icon: Icon(Icons.grid_view, size: 20),
          tooltip: 'Contact sheet (G)',
        ),
      ],
      selected: {layout},
      onSelectionChanged: (chosen) =>
          ref.read(cullControllerProvider.notifier).setLayout(chosen.single),
    );
  }
}

/// [_LayoutSwitch] where there is no room for both choices.
class LayoutToggle extends ConsumerWidget {
  const LayoutToggle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sheet = ref.watch(
      cullControllerProvider.select((s) => s.layout == ReviewLayout.sheet),
    );
    return IconButton(
      onPressed: () => ref
          .read(cullControllerProvider.notifier)
          .setLayout(sheet ? ReviewLayout.single : ReviewLayout.sheet),
      tooltip: sheet ? 'One photo' : 'Contact sheet',
      icon: Icon(sheet ? Icons.photo_outlined : Icons.grid_view),
    );
  }
}

/// Shows a photo from its JPG or from the preview in its RAW file. Has no
/// choice to offer for a photo that is only one of them.
class SourceSwitch extends ConsumerWidget {
  const SourceSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:offered, :choice, :shown) = ref.watch(
      cullControllerProvider.select((s) {
        final photo = s.currentPair;
        return (
          offered: photo != null && s.layout == ReviewLayout.single,
          choice: photo != null && photo.isPair,
          shown: photo != null && isRaw(previewPathFor(photo, s.source))
              ? PhotoSource.raw
              : PhotoSource.jpg,
        );
      }),
    );
    if (!offered) return const SizedBox.shrink();
    return Tooltip(
      message: choice
          ? 'Show the JPG or the RAW (R)'
          : shown == PhotoSource.raw
              ? 'This photo has no JPG'
              : 'This photo has no RAW file',
      child: SegmentedButton<PhotoSource>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: PhotoSource.jpg, label: Text('JPG')),
          ButtonSegment(value: PhotoSource.raw, label: Text('RAW')),
        ],
        selected: {shown},
        onSelectionChanged: choice
            ? (chosen) => ref
                .read(cullControllerProvider.notifier)
                .setSource(chosen.single)
            : null,
        // Still tells which of the two is shown when there is no choice.
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.raised
                : Colors.transparent,
          ),
        ),
      ),
    );
  }
}

/// [SourceSwitch] where there is no room for both choices: names the file that
/// is shown and leads to the other one.
class SourceToggle extends ConsumerWidget {
  const SourceToggle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final raw = ref.watch(
      cullControllerProvider.select((s) => s.source == PhotoSource.raw),
    );
    return MergeSemantics(
      child: Tooltip(
        message: raw ? 'Show the JPG' : 'Show the RAW',
        child: TextButton.icon(
          onPressed: ref.read(cullControllerProvider.notifier).toggleSource,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.inkMuted,
            // The line it is on gives it its height.
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          iconAlignment: IconAlignment.end,
          icon: const Icon(Icons.swap_horiz, size: 18),
          label: Text(raw ? 'RAW' : 'JPG'),
        ),
      ),
    );
  }
}

/// Names what it will do. Becomes the main action once there is nothing left
/// to decide.
class ExportButton extends ConsumerWidget {
  const ExportButton({
    super.key,
    required this.onPressed,
    this.narrow = false,
  });

  final VoidCallback onPressed;

  /// Puts the label on two lines where there is little width.
  final bool narrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:kept, :done) = ref.watch(
      cullControllerProvider.select(
        (s) => (kept: s.keptCount, done: s.undecidedCount == 0),
      ),
    );
    final what = kept == 0 ? 'kept' : '${formatCount(kept)} kept';
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        narrow ? 'Export\n$what' : 'Export $what',
        textAlign: TextAlign.center,
      ),
    );
    final style = narrow
        ? const ButtonStyle(
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            ),
          )
        : null;
    if (kept == 0) {
      return MergeSemantics(
        child: Tooltip(
          message: 'Keep a photo first',
          child: OutlinedButton(onPressed: null, style: style, child: label),
        ),
      );
    }
    return done
        ? FilledButton(onPressed: onPressed, style: style, child: label)
        : OutlinedButton(onPressed: onPressed, style: style, child: label);
  }
}
