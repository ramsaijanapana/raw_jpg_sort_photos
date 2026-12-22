import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/cull_session.dart';
import '../core/exporter.dart';
import '../core/models.dart';
import 'cull_controller.dart';
import 'progress_throttle.dart';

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
    final cull = ref.read(cullControllerProvider);
    final dir = cull.dir;
    if (dir == null || state.phase == ExportPhase.running) return;

    _cancelRequested = false;
    state = const ExportUiState(phase: ExportPhase.running);
    final throttle = ProgressThrottle((progress) {
      if (!ref.mounted) return;
      state = ExportUiState(phase: ExportPhase.running, progress: progress);
    });

    try {
      final result = await exportKept(
        source: dir,
        destination: Directory(destination),
        pairs: cull.pairs,
        session: CullSession(cull.flags),
        includeJpgs: includeJpgs,
        includeSidecars: includeSidecars,
        onProgress: throttle.add,
        shouldCancel: () => _cancelRequested,
      );
      if (!ref.mounted) return;
      state = ExportUiState(phase: ExportPhase.done, result: result);
    } on FileSystemException catch (e) {
      if (!ref.mounted) return;
      state = ExportUiState(
        phase: ExportPhase.error,
        message: 'Nothing was exported. ${e.osError?.message ?? e.message}: '
            '${e.path ?? destination}',
      );
    }
  }

  /// Stops after the file being copied. Files already copied stay.
  void cancel() => _cancelRequested = true;

  void reset() {
    if (state.phase != ExportPhase.running) state = const ExportUiState();
  }
}

final exportControllerProvider =
    NotifierProvider<ExportController, ExportUiState>(ExportController.new);
