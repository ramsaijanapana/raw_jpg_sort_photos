import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../services/file_pick_service.dart';
import '../../services/folder_access_service.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';
import '../widgets/folder_drop_target.dart';
import 'contact_sheet.dart';
import 'details_bar.dart';
import 'export_dialog.dart';
import 'filmstrip.dart';
import 'folder_menu.dart';
import 'review_messages.dart';
import 'review_shortcuts.dart';
import 'review_state.dart';
import 'shoot_map.dart';
import 'stage.dart';
import 'stage_images.dart';
import 'stage_zoom.dart';
import 'start_view.dart';
import 'top_bar.dart';

/// Where a shoot is gone through photo by photo, to keep or skip each one.
class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key, this.active = true});

  /// False while the other tab of the app is shown. The screen stays alive
  /// then, but must not react to keys and dropped folders.
  final bool active;

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  /// Why the folder that was just picked or dropped can't be used.
  String? _warning;

  late final _folderActions = FolderActions(
    open: _open,
    pick: _pick,
    readAgain: _readAgain,
  );

  @override
  void initState() {
    super.initState();
    // Another card can hold different photos under the very same paths.
    ref.listenManual(cullControllerProvider.select((s) => s.pairs), (_, _) {
      ref
        ..invalidate(previewProvider)
        ..invalidate(exifProvider);
    });
  }

  Future<void> _open(String path) async {
    if (!await _mayLeave()) return;
    setState(() => _warning = null);
    await ref.read(cullControllerProvider.notifier).openFolder(path);
  }

  Future<void> _pick() async {
    final picked = await ref
        .read(filePickServiceProvider)
        .pickDirectory(title: 'Open a folder of photos');
    if (mounted) await _openIfUsable(picked);
  }

  Future<void> _drop(String path) async {
    final checked = await FilePickService.checkFolder(path);
    if (!mounted) return;
    if (checked.path != null) {
      await ref.read(folderAccessProvider).remember(path);
    }
    if (mounted) await _openIfUsable(checked);
  }

  Future<void> _openIfUsable(PickResult result) async {
    final path = result.path;
    if (path != null) return _open(path);
    setState(() => _warning = result.warning);
  }

  Future<void> _readAgain() async {
    if (!await _mayLeave()) return;
    await ref.read(cullControllerProvider.notifier).reload();
  }

  /// Asks before giving up decisions that exist nowhere but on this screen.
  Future<bool> _mayLeave() async {
    final state = ref.read(cullControllerProvider);
    if (!state.saveFailed) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Give up your latest decisions?'),
        content: Text(
          'They could not be saved in ${p.basename(state.dir!.path)} and will '
          'be lost.',
        ),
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
    return mounted && (leave ?? false);
  }

  void _export() => showExportDialog(context, ref);

  void _showShortcuts() => showReviewShortcuts(
        context,
        ref.read(cullControllerProvider).layout,
      );

  @override
  Widget build(BuildContext context) {
    final photos = ref.watch(cullControllerProvider.select((s) => s.pairs));
    final compact = MediaQuery.sizeOf(context).width < compactWidth;
    return FolderDropTarget(
      message: 'Drop a folder to review its photos',
      onFolder: _drop,
      enabled: widget.active && (ModalRoute.isCurrentOf(context) ?? true),
      child: Material(
        color: AppColors.base,
        child: SafeArea(
          child: Column(
            children: [
              if (photos.isNotEmpty) ...[
                ReviewTopBar(
                  compact: compact,
                  folderActions: _folderActions,
                  onExport: _export,
                  onShortcuts: _showShortcuts,
                ),
                const _BarEdge(),
              ],
              ReviewMessages(
                compact: compact,
                warning: _warning,
                onDismissWarning: () => setState(() => _warning = null),
              ),
              Expanded(
                child: photos.isEmpty
                    ? StartView(_folderActions)
                    : _Photos(
                        // Nothing about the photos of one folder holds for
                        // those of another.
                        key: ObjectKey(photos),
                        active: widget.active,
                        compact: compact,
                        onExport: _export,
                        onShortcuts: _showShortcuts,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The line under the top bar. Moves while another folder is being read.
class _BarEdge extends ConsumerWidget {
  const _BarEdge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loading = ref.watch(cullControllerProvider.select((s) => s.loading));
    return SizedBox(
      height: 2,
      child: loading
          ? const LinearProgressIndicator(semanticsLabel: 'Reading the folder')
          : const Align(alignment: Alignment.topCenter, child: Divider()),
    );
  }
}

/// The photos of the open folder, one by one or as a contact sheet.
class _Photos extends ConsumerStatefulWidget {
  const _Photos({
    super.key,
    required this.active,
    required this.compact,
    required this.onExport,
    required this.onShortcuts,
  });

  final bool active;
  final bool compact;
  final VoidCallback onExport;
  final VoidCallback onShortcuts;

  @override
  ConsumerState<_Photos> createState() => _PhotosState();
}

class _PhotosState extends ConsumerState<_Photos> {
  final _stage = GlobalKey<StageState>();
  final _sheet = GlobalKey<ContactSheetState>();
  final _zoom = StageZoom();
  late final _images = StageImages(
    (path, onChange) => ref.listenManual(
      previewProvider(path),
      (_, preview) => onChange(preview),
      fireImmediately: true,
    ),
  );

  /// Whether no photo passes the filter.
  late bool _nothingToShow =
      ref.read(cullControllerProvider.select((s) => s.visible.isEmpty));
  Timer? _decisionShown;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      cullControllerProvider.select(
        (s) => (
          filter: s.filter,
          nothing: s.visible.isEmpty,
          hidden: s.currentPair != null && !s.matchesFilter(s.currentPair!),
        ),
      ),
      (before, now) => _onFiltered(
        decided: before?.filter == now.filter,
        nothing: now.nothing,
        currentHidden: now.hidden,
      ),
    );
  }

  @override
  void dispose() {
    _decisionShown?.cancel();
    _images.dispose();
    _zoom.dispose();
    super.dispose();
  }

  /// A decision can take the current photo, or even the last one, out of the
  /// filter. It stays up for as long as any decision is shown before the
  /// screen moves on.
  void _onFiltered({
    required bool decided,
    required bool nothing,
    required bool currentHidden,
  }) {
    _decisionShown?.cancel();
    void update() {
      if (nothing != _nothingToShow) setState(() => _nothingToShow = nothing);
    }

    if (!currentHidden || !decided) return update();
    // Leaves the first word to the controller, which goes on by itself.
    _decisionShown = Timer(
      advanceDelay + const Duration(milliseconds: 20),
      () {
        update();
        final state = ref.read(cullControllerProvider);
        // On a single photo a decision can be looked at and changed even at
        // the end of the filter. The sheet no longer has that photo.
        if (state.layout == ReviewLayout.sheet) {
          ref.read(cullControllerProvider.notifier).setFilter(state.filter);
        }
      },
    );
  }

  /// Whether the photo that a decision would be about can be seen.
  bool get _photoInSight {
    final state = ref.read(cullControllerProvider);
    final photo = state.currentPair;
    return photo != null &&
        !_nothingToShow &&
        (state.layout == ReviewLayout.single || state.matchesFilter(photo));
  }

  void _onAction(ReviewAction action) {
    final controller = ref.read(cullControllerProvider.notifier);
    switch (action) {
      case ReviewAction.previous:
        controller.nav(-1);
      case ReviewAction.next:
        controller.nav(1);
      case ReviewAction.rowUp:
        _sheet.currentState?.moveRows(-1);
      case ReviewAction.rowDown:
        _sheet.currentState?.moveRows(1);
      case ReviewAction.first:
        controller.first();
      case ReviewAction.last:
        controller.last();
      case ReviewAction.keep:
        if (_photoInSight) controller.keep();
      case ReviewAction.skip:
        if (_photoInSight) controller.skip();
      case ReviewAction.clear:
        if (_photoInSight) controller.unflag();
      case ReviewAction.undo:
        controller.undo();
      case ReviewAction.open:
        if (_photoInSight) controller.setLayout(ReviewLayout.single);
      case ReviewAction.zoom:
        _stage.currentState?.toggleZoom();
      case ReviewAction.holdZoom:
        if (_photoInSight) _zoom.hold = !_zoom.hold;
      case ReviewAction.switchFile:
        // With only one file there is nothing to see of a switch, which would
        // then come as a surprise on the next photo.
        final photo = ref.read(cullControllerProvider).currentPair;
        if (_photoInSight && photo!.isPair) controller.toggleSource();
      case ReviewAction.exposure:
        ref.read(showExposureProvider.notifier).toggle();
      case ReviewAction.switchLayout:
        final single =
            ref.read(cullControllerProvider).layout == ReviewLayout.single;
        controller.setLayout(single ? ReviewLayout.sheet : ReviewLayout.single);
      case ReviewAction.help:
        widget.onShortcuts();
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    final single = ref.watch(
      cullControllerProvider.select((s) => s.layout == ReviewLayout.single),
    );
    // On a phone held sideways the height is better spent on the photo.
    final roomForFilmstrip = MediaQuery.sizeOf(context).height >= 480;
    return ReviewKeyboard(
      active: widget.active,
      onAction: _onAction,
      child: Column(
        children: [
          Expanded(
            child: _nothingToShow
                ? NothingToShow(onExport: widget.onExport)
                : single
                    ? Stage(key: _stage, zoom: _zoom, images: _images)
                    : ContactSheet(key: _sheet, compact: compact),
          ),
          if (!_nothingToShow) DetailsBar(compact: compact),
          ShootMap(compact: compact),
          // Stays when it is empty, so that the map does not move from one
          // filter to the next.
          if (single && roomForFilmstrip) Filmstrip(compact: compact),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
