import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/message_banner.dart';
import 'folder_drawing.dart';

/// The Sort screen before a folder is chosen: all of it takes one.
class SortInvitation extends StatefulWidget {
  const SortInvitation({
    super.key,
    required this.onChoose,
    this.problem,
    this.onDismissProblem,
  });

  final VoidCallback onChoose;

  /// Why the last folder could not be taken.
  final String? problem;
  final VoidCallback? onDismissProblem;

  @override
  State<SortInvitation> createState() => _SortInvitationState();
}

class _SortInvitationState extends State<SortInvitation> {
  static bool get _canDrop =>
      !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);

  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= compactWidth;
    const drawing = ExcludeSemantics(
      child: FolderDrawing(
        name: 'Your folder',
        subfolders: {'RAW': null, 'JPG': null},
        sheetHeight: 56,
      ),
    );
    final problem = [
      if (widget.problem case final message?) ...[
        const SizedBox(height: 24),
        MessageBanner(
          message: message,
          tone: MessageTone.problem,
          onDismiss: widget.onDismissProblem,
        ),
      ],
    ];

    return SafeArea(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // The button says and does the same.
          excludeFromSemantics: true,
          onTap: widget.onChoose,
          child: Container(
            margin: EdgeInsets.all(isWide ? 16 : 0),
            decoration: isWide
                ? BoxDecoration(
                    border: Border.all(
                      color: _hovering ? AppColors.inkFaint : AppColors.line,
                    ),
                    borderRadius: const BorderRadius.all(AppRadius.panel),
                  )
                : null,
            alignment: Alignment.center,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isWide ? 860 : 480),
                child: isWide
                    ? Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: _words(context)),
                              const SizedBox(width: 56),
                              const Expanded(child: drawing),
                            ],
                          ),
                          ...problem,
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _words(context),
                          ...problem,
                          const SizedBox(height: 40),
                          drawing,
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _words(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text('Choose a folder of photos', style: text.headlineMedium),
        ),
        const SizedBox(height: 10),
        Text(
          'RAW files go into one subfolder and JPGs into another. You see '
          'where every photo goes before anything is moved.',
          style: text.bodyMedium?.copyWith(color: AppColors.inkMuted),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            visualDensity: VisualDensity.standard,
          ),
          onPressed: widget.onChoose,
          icon: const Icon(Icons.folder_open, size: 20),
          label: const Text('Choose folder'),
        ),
        if (_canDrop) ...[
          const SizedBox(height: 12),
          Text(
            'or drop one here',
            style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
          ),
        ],
      ],
    );
  }
}
