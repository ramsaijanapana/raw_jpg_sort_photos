import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../state/export_controller.dart';
import '../state/sort_controller.dart';
import 'unsaved_decisions.dart';

/// Lets work on the photos come to a good end before the window closes, and
/// asks first if that would cut it short.
///
/// Closing in the middle would lose no photo, but leave files behind that are
/// as large as photos and hidden from view.
class CloseGuard extends ConsumerStatefulWidget {
  const CloseGuard({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CloseGuard> createState() => _CloseGuardState();
}

class _CloseGuardState extends ConsumerState<CloseGuard> with WindowListener {
  late final AppLifecycleListener _lifecycle;
  bool _isAsking = false;
  bool _isLeaving = false;

  // The systems have different ways to go about this. The close button of the
  // window ends up in one place, quitting from a menu or logging out in the
  // other, and sometimes one leads on to the other.

  @override
  Future<void> onWindowClose() async {
    if (await _mayClose()) await windowManager.destroy();
  }

  Future<AppExitResponse> _onExitRequested() async =>
      await _mayClose() ? AppExitResponse.exit : AppExitResponse.cancel;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
    windowManager.addListener(this);
    unawaited(_holdWindow());
  }

  Future<void> _holdWindow() async {
    if (kIsWeb || Platform.isAndroid || Platform.isIOS) return;
    try {
      await windowManager.setPreventClose(true);
    } on MissingPluginException {
      // Running without a window of its own, as in tests.
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _lifecycle.dispose();
    super.dispose();
  }

  Future<bool> _mayClose() async {
    if (_isLeaving) return true;
    // The question is on the screen already.
    if (_isAsking) return false;
    _isAsking = true;
    try {
      return _isLeaving = await _mayStopWork() &&
          mounted &&
          await mayGiveUpDecisions(context, ref);
    } finally {
      _isAsking = false;
    }
  }

  Future<bool> _mayStopWork() async {
    final work = _workInProgress();
    if (work == null) return true;
    final mayClose = await showDialog<bool>(
      context: context,
      builder: (_) => _StopDialog(work),
    );
    return mayClose ?? false;
  }

  _Work? _workInProgress() {
    final sort = ref.read(sortControllerProvider);
    return switch (sort.phase) {
      SortPhase.sorting => sort.movesFiles ? _Work.moving : _Work.copying,
      SortPhase.undoing => _Work.undoing,
      _ when ref.read(_isWorkingProvider) => _Work.exporting,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final _isWorkingProvider = Provider.autoDispose<bool>(
  (ref) =>
      ref.watch(sortControllerProvider.select((sort) => sort.busy)) ||
      ref.watch(exportControllerProvider).phase == ExportPhase.running,
);

enum _Work {
  moving(
    question: 'Stop moving photos and close?',
    consequence:
        'The current photo is finished first. The others stay where they are.',
    no: 'Keep moving',
  ),
  copying(
    question: 'Stop copying photos and close?',
    consequence:
        'The current photo is finished first. You can copy the others later.',
    no: 'Keep copying',
  ),
  exporting(
    question: 'Stop exporting and close?',
    consequence:
        'The current photo is finished first. You can export the others later.',
    no: 'Keep exporting',
  ),

  /// Can't be stopped, because nobody could take back the rest afterwards.
  undoing(
    question: 'Files are being put back',
    consequence: 'The window closes when all of them are.',
    no: 'Stay here',
  );

  const _Work({
    required this.question,
    required this.consequence,
    required this.no,
  });

  final String question;
  final String consequence;
  final String no;
}

/// Asks whether to stop [work], and then stays until it has come to its end.
///
/// Closes with true when the window may close as well.
class _StopDialog extends ConsumerStatefulWidget {
  const _StopDialog(this.work);

  final _Work work;

  @override
  ConsumerState<_StopDialog> createState() => _StopDialogState();
}

class _StopDialogState extends ConsumerState<_StopDialog> {
  late bool _isWaiting = widget.work == _Work.undoing;

  @override
  void initState() {
    super.initState();
    ref.listenManual(_isWorkingProvider, fireImmediately: true, (_, working) {
      // After the dialog has been built, should it be over that quickly.
      if (!working) scheduleMicrotask(_onWorkDone);
    });
  }

  void _onWorkDone() {
    if (!mounted) return;
    // Files that could not be put back have to be seen, and so has the report
    // when the work was done before the question was answered.
    final undo = ref.read(sortControllerProvider).undo;
    final isPutBack = undo != null && undo.failures.isEmpty;
    Navigator.of(context)
        .pop(_isWaiting && (widget.work != _Work.undoing || isPutBack));
  }

  void _stop() {
    ref.read(sortControllerProvider.notifier).cancel();
    ref.read(exportControllerProvider.notifier).cancel();
    setState(() => _isWaiting = true);
  }

  @override
  Widget build(BuildContext context) {
    final work = widget.work;
    void close(bool window) => Navigator.of(context).pop(window);
    if (_isWaiting && work != _Work.undoing) {
      return AlertDialog(
        title: const Text('Stopping after this photo'),
        content: const Text('The window closes as soon as it is finished.'),
        actions: [
          // For a drive that has stopped answering.
          TextButton(
            onPressed: () => close(true),
            child: const Text('Close now'),
          ),
        ],
      );
    }
    return AlertDialog(
      title: Text(work.question),
      content: Text(work.consequence),
      actions: [
        if (!_isWaiting)
          TextButton(onPressed: _stop, child: const Text('Stop and close')),
        FilledButton(
          autofocus: true,
          onPressed: () => close(false),
          child: Text(work.no),
        ),
      ],
    );
  }
}
