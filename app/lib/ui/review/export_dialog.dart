import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/models.dart';
import '../../services/file_pick_service.dart';
import '../../services/folder_access_service.dart';
import '../../services/prefs_service.dart';
import '../../state/cull_controller.dart';
import '../../state/export_controller.dart';
import '../counts.dart';
import '../theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/message_banner.dart';
import '../widgets/middle_ellipsis.dart';
import 'folder_menu.dart';

/// Copies the kept photos somewhere else, in one dialog from the choice to the
/// outcome.
Future<void> showExportDialog(BuildContext context, WidgetRef ref) {
  ref.read(exportControllerProvider.notifier).reset();
  return showAppDialog(context, (_) => const _ExportDialog());
}

class _ExportDialog extends ConsumerWidget {
  const _ExportDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final export = ref.watch(exportControllerProvider);
    final result = export.result;
    return PopScope(
      // A click beside the dialog must neither hide a running export nor take
      // away the list of what went wrong. Only the buttons do.
      canPop: export.phase != ExportPhase.running &&
          (result == null || _isComplete(result)),
      child: switch (export.phase) {
        // Every try starts afresh, with the folder that is open by then. One
        // can fail before the progress has come into view.
        ExportPhase.idle ||
        ExportPhase.error =>
          _Choice(key: ObjectKey(export), problem: export.message),
        ExportPhase.running => _Progress(export.progress),
        ExportPhase.done => _Outcome(result!, photos: export.photos),
      },
    );
  }
}

bool _isComplete(ExportResult result) =>
    result.failures.isEmpty &&
    !result.cancelled &&
    result.stoppedReason == null;

/// The frame around every step, which changes size from one to the next.
class _Step extends StatelessWidget {
  const _Step({
    required this.title,
    required this.content,
    required this.actions,
  });

  final String title;
  final List<Widget> content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(title),
      content: AnimatedSize(
        duration: motionOf(context),
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: content,
          ),
        ),
      ),
      actions: actions,
    );
  }
}

/// What to copy, and then where to. Comes back with the reason when the export
/// could not even begin.
class _Choice extends ConsumerStatefulWidget {
  const _Choice({super.key, required this.problem});

  final String? problem;

  @override
  ConsumerState<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends ConsumerState<_Choice> {
  late bool _jpgs = ref.read(prefsServiceProvider).exportJpgs;
  late bool _sidecars = ref.read(prefsServiceProvider).exportSidecars;

  /// The folder that this is about, whichever is open by the time that the
  /// place for the copies is chosen.
  late final String _folder;
  late final List<PhotoPair> _kept;
  bool _picking = false;

  /// Why the folder that was picked can't be used.
  String? _warning;

  @override
  void initState() {
    super.initState();
    final review = ref.read(cullControllerProvider);
    _folder = review.dir!.path;
    _kept = [
      for (final photo in review.pairs)
        if (review.flagOf(photo) == CullFlag.keep) photo,
    ];
  }

  Future<void> _pickAndExport() async {
    setState(() {
      _picking = true;
      _warning = null;
    });
    final picked = await ref.read(filePickServiceProvider).pickDirectory(
          title: 'Choose a folder for the exported photos',
        );
    if (!mounted) return;
    final destination = picked.path;
    if (destination == null) {
      setState(() {
        _picking = false;
        _warning = picked.warning;
      });
      return;
    }
    unawaited(
      ref.read(exportControllerProvider.notifier).run(
            folder: _folder,
            destination: destination,
            includeJpgs: _jpgs,
            includeSidecars: _sidecars,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.read(prefsServiceProvider);
    final matchingJpgs = _kept.where((photo) => photo.isPair).length;
    final onlyJpgs = _kept.where((photo) => photo.raw == null).length;
    final edits =
        _kept.fold(0, (count, photo) => count + photo.sidecars.length);
    final problem = _warning ?? widget.problem;
    final muted = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(color: AppColors.inkMuted);

    // Only a folder that took the place of another can have none.
    final hasKept = _kept.isNotEmpty;
    return _Step(
      title: hasKept
          ? 'Export ${countOf(_kept.length, 'kept photo')}'
          : 'No kept photos yet',
      content: [
        if (problem != null) ...[
          MessageBanner(message: problem, tone: MessageTone.problem),
          const SizedBox(height: 16),
        ],
        if (hasKept)
          Text(
            'Copies them to a folder you choose. The originals stay where they '
            'are.',
            style: muted,
          ),
        if (matchingJpgs > 0) ...[
          const SizedBox(height: 8),
          _Option(
            label: 'Include the matching JPGs',
            detail: countOf(matchingJpgs, 'file'),
            value: _jpgs,
            onChanged: (value) {
              setState(() => _jpgs = value);
              unawaited(prefs.setExportJpgs(value));
            },
          ),
          if (onlyJpgs > 0)
            Padding(
              padding: const EdgeInsets.only(left: 32, bottom: 8),
              child: Text(
                onlyJpgs == 1
                    ? '1 photo exists only as a JPG and is always copied.'
                    : '${formatCount(onlyJpgs)} photos exist only as JPGs and '
                        'are always copied.',
                style: muted,
              ),
            ),
        ],
        if (edits > 0)
          _Option(
            label: 'Include the XMP edits',
            detail: countOf(edits, 'file'),
            value: _sidecars,
            onChanged: (value) {
              setState(() => _sidecars = value);
              unawaited(prefs.setExportSidecars(value));
            },
          ),
      ],
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: _picking || !hasKept ? null : _pickAndExport,
          child: const Text('Choose a folder and export'),
        ),
      ],
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.label,
    required this.detail,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: const BorderRadius.all(AppRadius.control),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              ExcludeFocus(
                child: Checkbox(
                  value: value,
                  onChanged: (value) => onChanged(value!),
                  // The row is the target. The box lines up with the text.
                  visualDensity: const VisualDensity(
                    horizontal: VisualDensity.minimumDensity,
                    vertical: VisualDensity.minimumDensity,
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child:
                    Text(label, style: Theme.of(context).textTheme.bodyMedium),
              ),
              const SizedBox(width: 12),
              Text(detail, style: DataText.small),
            ],
          ),
        ),
      ),
    );
  }
}

class _Progress extends ConsumerStatefulWidget {
  const _Progress(this.progress);

  /// Null until the first file.
  final SortProgress? progress;

  @override
  ConsumerState<_Progress> createState() => _ProgressState();
}

class _ProgressState extends ConsumerState<_Progress> {
  bool _stopping = false;

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final fraction = progress == null || progress.total == 0
        ? null
        : progress.current / progress.total;
    return _Step(
      title: _stopping ? 'Stopping the export' : 'Exporting the kept photos',
      content: [
        LinearProgressIndicator(
          value: fraction,
          semanticsLabel: 'Export',
          semanticsValue:
              fraction == null ? null : '${(fraction * 100).round()}%',
        ),
        const SizedBox(height: 12),
        Text(
          progress == null
              ? ''
              : '${formatCount(progress.current)} of '
                  '${countOf(progress.total, 'file')}',
          style: DataText.medium,
        ),
        // The dialog asks for the height of what is in it before it knows the
        // width, and a shortened name has no answer to that.
        SizedBox(
          height: lineHeightIn(context, DataText.medium),
          child: MiddleEllipsis(
            progress?.fileName ?? '',
            style: DataText.medium.copyWith(color: AppColors.inkMuted),
          ),
        ),
      ],
      actions: [
        OutlinedButton(
          autofocus: true,
          onPressed: _stopping
              ? null
              : () {
                  ref.read(exportControllerProvider.notifier).cancel();
                  setState(() => _stopping = true);
                },
          child: Text(_stopping ? 'Stopping' : 'Stop'),
        ),
      ],
    );
  }
}

class _Outcome extends ConsumerWidget {
  const _Outcome(this.result, {required this.photos});

  final ExportResult result;

  /// How many were to be exported, each as one file or more.
  final int photos;

  String get _title {
    if (result.stoppedReason != null || result.cancelled) {
      return 'The export was stopped';
    }
    if (result.failures.isNotEmpty) return 'Not everything was copied';
    if (result.copied == 0 && result.alreadyThere > 0) {
      return 'Everything was already there';
    }
    return '${countOf(photos, 'photo')} exported';
  }

  /// The files that were not copied, by reason. When a card fails there can be
  /// hundreds of them that all have the same.
  Map<String, List<String>> get _failed {
    final names = <String, List<String>>{};
    for (final failure in result.failures) {
      (names[failure.reason] ??= []).add(p.basename(failure.path));
    }
    return names;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.read(folderAccessProvider);
    final folder = p.basename(result.outputPath);
    final ExportResult(:copied, :alreadyThere) = result;
    final failed = result.failures.length;
    return _Step(
      title: _title,
      content: [
        if (result.stoppedReason case final reason?) ...[
          MessageBanner(message: reason, tone: MessageTone.problem),
          const SizedBox(height: 12),
        ],
        Semantics(
          liveRegion: true,
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // With everything there already, "0 files copied" would sound
              // as if something had gone wrong.
              if (copied > 0 || alreadyThere == 0)
                _Line(
                  Icons.file_copy_outlined,
                  '${countOf(copied, 'file')} copied to $folder',
                ),
              if (alreadyThere > 0)
                _Line(
                  Icons.done_all,
                  '${countOf(alreadyThere, 'file')} '
                  '${alreadyThere == 1 ? 'was' : 'were'} already '
                  '${copied > 0 ? 'there' : 'in $folder'}',
                ),
              if (result.renamed > 0)
                _Line(
                  Icons.drive_file_rename_outline,
                  '${countOf(result.renamed, 'photo')} got a number at the end '
                  'of the name, because a different photo there has the same '
                  'name',
                ),
              if (failed > 0)
                _Line(
                  Icons.warning_amber_rounded,
                  '${countOf(failed, 'file')} could not be copied',
                  color: AppColors.sun,
                ),
            ],
          ),
        ),
        for (final MapEntry(key: reason, value: names) in _failed.entries)
          Padding(
            padding: const EdgeInsets.only(left: 32, bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  reason,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: AppColors.inkMuted),
                ),
                Text(names.join(', '), style: DataText.medium),
              ],
            ),
          ),
        if (result.cancelled || result.stoppedReason != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'To copy the rest, export to the same folder again. Files that '
              'are already there are left alone.',
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: AppColors.inkMuted),
            ),
          ),
      ],
      actions: [
        if (access.canReveal)
          TextButton(
            onPressed: () => revealFolder(
              access,
              ScaffoldMessenger.of(context),
              result.outputPath,
            ),
            child: Text('Show in ${access.fileManagerName}'),
          ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// One part of the outcome.
class _Line extends StatelessWidget {
  const _Line(this.icon, this.text, {this.color = AppColors.inkMuted});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
