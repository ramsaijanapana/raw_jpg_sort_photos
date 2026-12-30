import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../theme.dart';

/// Lets a folder be dropped on [child] on desktop. Dropping a file means the
/// folder it is in.
class FolderDropTarget extends StatefulWidget {
  const FolderDropTarget({
    super.key,
    required this.message,
    required this.onFolder,
    required this.enabled,
    required this.child,
  });

  /// Shown over [child] while something is dragged above it.
  final String message;
  final ValueChanged<String> onFolder;

  /// Must be false while the screen is not in front. The shell keeps both
  /// screens alive, and a hidden target still receives drops.
  final bool enabled;

  final Widget child;

  static bool get _supported =>
      !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);

  @override
  State<FolderDropTarget> createState() => _FolderDropTargetState();
}

class _FolderDropTargetState extends State<FolderDropTarget> {
  bool _hovering = false;

  void _setHovering(bool value) {
    // Disabling the target ends a hover too, but reports it in the middle of
    // the rebuild that disabled it. Nothing is showing then anyway.
    if (!widget.enabled) {
      _hovering = value;
    } else {
      setState(() => _hovering = value);
    }
  }

  Future<void> _onDrop(DropDoneDetails details) async {
    _setHovering(false);
    final path = details.files.firstOrNull?.path;
    if (path == null || path.isEmpty) return;
    final isFolder = await FileSystemEntity.isDirectory(path);
    if (mounted) widget.onFolder(isFolder ? path : p.dirname(path));
  }

  @override
  Widget build(BuildContext context) {
    if (!FolderDropTarget._supported) return widget.child;
    return DropTarget(
      enable: widget.enabled,
      onDragEntered: (_) => _setHovering(true),
      onDragExited: (_) => _setHovering(false),
      onDragDone: _onDrop,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          if (_hovering && widget.enabled)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.base.withValues(alpha: 0.92),
                    border: Border.all(color: AppColors.accent, width: 2),
                    borderRadius: const BorderRadius.all(AppRadius.panel),
                  ),
                  child: Center(
                    child: Text(
                      widget.message,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
