import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/cull_session.dart';
import '../core/exporter.dart';
import '../core/models.dart';
import 'cull_controller.dart';
import 'folder_paths.dart';
import 'progress_throttle.dart';
import 'sort_controller.dart';

enum ExportPhase { idle, running, done, error }

class ExportUiState {
  const ExportUiState({
    this.phase = ExportPhase.idle,
    this.progress,
    this.result,
    this.message,
  });

  final ExportPhase phase;
  final SortProgress? progress;

  /// Set when [phase] is done. Check its `failures`, `cancelled` and
  /// `stoppedReason`: done does not mean that every file was copied.
  final ExportResult? result;

  /// Set when [phase] is error.
  final String? message;
}

/// Copies the kept photos of the open folder somewhere else.
class ExportController extends Notifier<ExportUiState> {
  bool _cancelRequested = false;

  @override
  ExportUiState build() => const ExportUiState();

  Future<void> run({
    required String destination,
    required bool includeJpgs,
    required bool includeSidecars,
  }) async {
    final folder = ref.read(cullControllerProvider).dir;
    if (folder == null || state.phase == ExportPhase.running) return;

    _cancelRequested = false;
    state = const ExportUiState(phase: ExportPhase.running);
    final reviewed = await photoFoldersOf(folder.path);
    if (reviewed.contains(await realPath(destination))) {
      return _fail(
        'You are reviewing the photos in “${p.basename(destination)}” right '
        'now. Choose another folder for the copies.',
      );
    }
    if (await _isOnTheMove(folder)) {
      return _fail(
        'The photos in “${p.basename(folder.path)}” are being moved right now. '
        'Try again when that is done.',
      );
    }
    if (!ref.mounted) return;
    final throttle = ProgressThrottle((progress) {
      if (!ref.mounted) return;
      state = ExportUiState(phase: ExportPhase.running, progress: progress);
    });

    final cull = ref.read(cullControllerProvider);
    final ExportResult result;
    try {
      result = await exportKept(
        source: cull.dir!,
        destination: Directory(destination),
        pairs: cull.pairs,
        session: CullSession(cull.flags),
        includeJpgs: includeJpgs,
        includeSidecars: includeSidecars,
        onProgress: throttle.add,
        shouldCancel: () => _cancelRequested,
      );
    } on FileSystemException {
      return _fail(
        '“${p.basename(destination)}” can’t be used. It may have been moved, '
        'or its drive may be disconnected.',
      );
    }
    if (!ref.mounted) return;
    state = ExportUiState(phase: ExportPhase.done, result: result);
  }

  /// Whether a sort, or taking one back, is moving photos of [folder].
  Future<bool> _isOnTheMove(Directory folder) async {
    final sort = ref.read(sortControllerProvider);
    return sort.busy &&
        sort.movesFiles &&
        await sharePhotos(folder.path, sort.inputPath!);
  }

  void _fail(String why) {
    if (!ref.mounted) return;
    state = ExportUiState(
      phase: ExportPhase.error,
      message: 'Nothing was exported. $why',
    );
  }

  /// Stops after the file being copied. Files already copied stay.
  void cancel() => _cancelRequested = true;

  void reset() {
    if (state.phase != ExportPhase.running) state = const ExportUiState();
  }
}

final exportControllerProvider =
    NotifierProvider<ExportController, ExportUiState>(ExportController.new);
