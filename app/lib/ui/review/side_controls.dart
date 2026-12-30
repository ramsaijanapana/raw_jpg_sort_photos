import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../state/cull_controller.dart';
import '../theme.dart';
import '../widgets/middle_ellipsis.dart';
import 'details_bar.dart';
import 'folder_menu.dart';
import 'top_bar.dart';

/// The photos with every control beside them, for a window with little height
/// such as that of a phone held sideways.
///
/// Bars above and below would take most of that height away from the photo,
/// while a photo as high as the window leaves room at its sides anyway. Skip
/// and Keep are in the corners, where the thumbs are.
class SideControls extends ConsumerWidget {
  const SideControls({
    super.key,
    required this.folderActions,
    required this.onExport,
    required this.deciding,
    required this.child,
  });

  final FolderActions folderActions;
  final VoidCallback onExport;

  /// False while there is no photo to decide on.
  final bool deciding;

  /// The photos.
  final Widget child;

  static const _margin = 8.0;

  /// What both sides take together.
  static double widthOf(BuildContext context) =>
      2 * (_sideWidthOf(context) + 2 * _margin);

  static double _sideWidthOf(BuildContext context) =>
      88 * math.min(1.5, textScaleOf(context));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offersOtherFile = ref.watch(
      cullControllerProvider.select(
        (s) =>
            s.layout == ReviewLayout.single &&
            (s.currentPair?.isPair ?? false),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Side(
          controls: [
            FolderMenu(folderActions, narrow: true),
            const FilterMenu(),
          ],
          details: deciding ? _Details(showFiles: !offersOtherFile) : null,
          forThumb: [
            if (deciding)
              const DecisionButton(CullFlag.skip, thumb: Axis.vertical),
          ],
        ),
        Expanded(child: child),
        _Side(
          controls: [
            ExportButton(onPressed: onExport, narrow: true),
            const LayoutToggle(),
            if (deciding && offersOtherFile) const SourceToggle(),
          ],
          forThumb: [
            if (deciding) ...const [
              UndoButton(thumb: true),
              DecisionButton(CullFlag.keep, thumb: Axis.vertical),
            ],
          ],
        ),
      ],
    );
  }
}

/// The controls on one side of the photos.
class _Side extends StatelessWidget {
  const _Side({
    required this.controls,
    this.details,
    required this.forThumb,
  });

  /// From the top down. They scroll where large text leaves too little room.
  final List<Widget> controls;

  /// Gets the height that is left.
  final Widget? details;

  /// At the bottom, and never pushed out of there.
  final List<Widget> forThumb;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: SideControls._sideWidthOf(context),
      margin: const EdgeInsets.all(SideControls._margin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: controls,
                      ),
                    ),
                  ),
                  if (details != null) Expanded(child: details!),
                ],
              ),
            ),
          ),
          ...forThumb,
        ],
      ),
    );
  }
}

/// Name, files and exposure of the current photo, one below the other. Shows
/// as many lines as there is height for.
class _Details extends ConsumerWidget {
  const _Details({required this.showFiles});

  final bool showFiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo =
        ref.watch(cullControllerProvider.select((s) => s.currentPair));
    if (photo == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final lines =
              constraints.maxHeight ~/ PhotoFacts.lineHeightOf(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (lines > 0)
                MiddleEllipsis(photo.id, style: DataText.medium),
              if (lines > 1)
                PhotoFacts(photo, showFiles: showFiles, lines: lines - 1),
            ],
          );
        },
      ),
    );
  }
}
