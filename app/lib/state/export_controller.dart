import 'dart:async';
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
    this.photos = 0,
    this.message,
  });

  final ExportPhase phase;
  final SortProgress? progress;

  /// Set when [phase] is done. Check its `failures`, `cancelled` and
  /// `stoppedReason`: done does not mean that every file was copied.
  final ExportResult? result;

  /// How many photos were to be copied, each as one file or more. Set when
  /// [phase] is done, because Review can have another folder open by then.
  final int photos;

  /// Set when [phase] is error.
  final String? message;
}

/// Copies the kept photos of the open folder somewhere else.
class ExportController extends Notifier<ExportUiState> {
  bool _cancelRequested = false;

  @override
  ExportUiState build() => const ExportUiState();

  /// Copies the photos that are kept in [folder], which is the one that Review
  /// showed when the person asked for it.
  ///
  /// Copies nothing if Review shows another one by now. A folder that takes
  /// long to read gives everybody the time to ask for this in between.
  Future<void> run({
    required String folder,
    required String destination,
    required bool includeJpgs,
    required bool includeSidecars,
  }) async {
    if (state.phase == ExportPhase.running) return;

    _cancelRequested = false;
    state = const ExportUiState(phase: ExportPhase.running);
    final isOnTheMove = await _isOnTheMove(folder);
    final staysInPlace =
        (await photoFoldersOf(folder)).contains(await realPath(destination));
    if (!ref.mounted) return;
    final review = await _reviewAtRest();
    if (!ref.mounted) return;
    final open = review.dir!.path;
    if (!p.equals(open, folder)) {
      return _fail(
        'Another folder, “${p.basename(open)}”, has been opened in the '
        'meantime.',
      );
    }
    if (staysInPlace) {
      return _fail(
        'You are reviewing the photos in “${p.basename(destination)}” right '
        'now. Choose another folder for the copies.',
      );
    }
    if (isOnTheMove) {
      return _fail(
        'The photos in “${p.basename(folder)}” are being moved right now. '
        'Try again when that is done.',
      );
    }
    final cull = ref.read(cullControllerProvider.notifier);
    if (!await cull.isStillThere()) {
      return _fail(
        'Other photos are in the place of “${p.basename(folder)}” now. Read '
        'the folder again to see them.',
      );
    }
    if (!ref.mounted) return;
    final throttle = ProgressThrottle((progress) {
      if (!ref.mounted) return;
      state = ExportUiState(phase: ExportPhase.running, progress: progress);
    });

    final ExportResult result;
    try {
      result = await exportKept(
        source: review.dir!,
        destination: Directory(destination),
        pairs: review.pairs,
        session: CullSession(review.flags),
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
    state = ExportUiState(
      phase: ExportPhase.done,
      result: result,
      photos: review.keptCount,
    );
  }

  /// What Review shows as soon as it is not reading a folder. It can be about
  /// to show another one, or the same with the photos where a sort has put
  /// them.
  Future<CullState> _reviewAtRest() async {
    await ref.read(sortControllerProvider.notifier).toldReview;
    final atRest = Completer<CullState>();
    final watching = ref.listen(cullControllerProvider, (_, review) {
      if (!review.loading && !atRest.isCompleted) atRest.complete(review);
    }, fireImmediately: true);
    return atRest.future.whenComplete(watching.close);
  }

  /// Whether a sort, or taking one back, is moving photos of [folder].
  Future<bool> _isOnTheMove(String folder) async {
    final sort = ref.read(sortControllerProvider);
    return sort.busy &&
        sort.movesFiles &&
        await sharePhotos(folder, sort.inputPath!);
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
