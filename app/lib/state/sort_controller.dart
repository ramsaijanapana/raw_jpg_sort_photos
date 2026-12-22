import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/sorter.dart';
import '../services/file_pick_service.dart';
import '../services/folder_access_service.dart';
import '../services/prefs_service.dart';
import 'cull_controller.dart';
import 'progress_throttle.dart';

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

enum SortPhase {
  idle,
  sorting,
  done,
  error,
  empty,
  cancelled,
  undoing,
  undone,
}

class SortUiState {
  const SortUiState({
    this.phase = SortPhase.idle,
    this.inputPath,
    this.outputPath,
    this.plan,
    this.planning = false,
    this.progress,
    this.result,
    this.undo,
    this.message,
    this.includeSidecars = true,
    this.onConflict = ConflictPolicy.skip,
  });

  final SortPhase phase;
  final String? inputPath;

  /// Null means "in the same folder", which moves files instead of copying.
  final String? outputPath;

  /// What pressing the button would do. Null until it has been worked out.
  final SortPlan? plan;
  final bool planning;

  final SortProgress? progress;

  /// Set once a sort has run, cancelled ones included.
  final SortResult? result;

  /// Set when [phase] is undone.
  final UndoResult? undo;

  /// Explains the phases error, empty and cancelled.
  final String? message;

  final bool includeSidecars;
  final ConflictPolicy onConflict;

  bool get busy => phase == SortPhase.sorting || phase == SortPhase.undoing;

  /// True when files will be moved rather than copied.
  bool get movesFiles =>
      outputPath == null ||
      outputPath == inputPath ||
      (inputPath != null &&
          FileSystemEntity.identicalSync(inputPath!, outputPath!));

  SortUiState copyWith({
    SortPhase? phase,
    Object? inputPath = _sentinel,
    Object? outputPath = _sentinel,
    Object? plan = _sentinel,
    bool? planning,
    Object? progress = _sentinel,
    Object? result = _sentinel,
    Object? undo = _sentinel,
    Object? message = _sentinel,
    bool? includeSidecars,
    ConflictPolicy? onConflict,
  }) {
    return SortUiState(
      phase: phase ?? this.phase,
      inputPath:
          inputPath == _sentinel ? this.inputPath : inputPath as String?,
      outputPath:
          outputPath == _sentinel ? this.outputPath : outputPath as String?,
      plan: plan == _sentinel ? this.plan : plan as SortPlan?,
      planning: planning ?? this.planning,
      progress:
          progress == _sentinel ? this.progress : progress as SortProgress?,
      result: result == _sentinel ? this.result : result as SortResult?,
      undo: undo == _sentinel ? this.undo : undo as UndoResult?,
      message: message == _sentinel ? this.message : message as String?,
      includeSidecars: includeSidecars ?? this.includeSidecars,
      onConflict: onConflict ?? this.onConflict,
    );
  }

  static const _sentinel = Object();
}

// ---------------------------------------------------------------------------
// Controller
// ---------------------------------------------------------------------------

class SortController extends Notifier<SortUiState> {
  bool _cancelRequested = false;
  int _planGeneration = 0;

  @override
  SortUiState build() {
    final prefs = ref.read(prefsServiceProvider);
    final saved = prefs.lastSortInputIfExists;
    if (saved != null) scheduleMicrotask(_refreshPlan);
    return SortUiState(
      inputPath: saved,
      planning: saved != null,
      includeSidecars: prefs.sortSidecars,
      onConflict:
          prefs.sortKeepBoth ? ConflictPolicy.keepBoth : ConflictPolicy.skip,
    );
  }

  // ---- Choosing ------------------------------------------------------------

  Future<void> pickInput() async {
    if (state.busy) return;
    final picked = await ref
        .read(filePickServiceProvider)
        .pickDirectory(title: 'Choose photo folder');
    if (!ref.mounted) return;
    if (picked.warning != null) return _fail(picked.warning!);
    if (picked.path != null) await setInput(picked.path!);
  }

  /// Takes a folder that was dropped on the window.
  Future<void> dropInput(String path) async {
    if (state.busy) return;
    final checked = await FilePickService.checkFolder(path);
    if (!ref.mounted) return;
    if (checked.warning != null) return _fail(checked.warning!);
    await ref.read(folderAccessProvider).remember(path);
    if (ref.mounted) await setInput(path);
  }

  /// Sets the folder to sort, remembers it, and starts working out a plan.
  Future<void> setInput(String path) async {
    if (state.busy) return;
    state = state.copyWith(
      phase: SortPhase.idle,
      inputPath: path,
      outputPath: null,
      result: null,
      undo: null,
      message: null,
    );
    unawaited(_refreshPlan());
    try {
      await ref.read(prefsServiceProvider).setLastSortInput(path);
    } catch (_) {
      // Prefs failure is non-fatal.
    }
  }

  Future<void> pickOutput() async {
    if (state.busy) return;
    final picked = await ref
        .read(filePickServiceProvider)
        .pickDirectory(title: 'Choose output folder');
    if (!ref.mounted) return;
    if (picked.warning != null) return _fail(picked.warning!);
    if (picked.path != null) _setOutput(picked.path);
  }

  /// Goes back to sorting within the chosen folder.
  void clearOutput() {
    if (!state.busy) _setOutput(null);
  }

  void _setOutput(String? path) {
    state = state.copyWith(
      phase: SortPhase.idle,
      outputPath: path,
      result: null,
      undo: null,
      message: null,
    );
    unawaited(_refreshPlan());
  }

  void setIncludeSidecars(bool value) {
    if (state.busy) return;
    state = state.copyWith(includeSidecars: value);
    unawaited(ref.read(prefsServiceProvider).setSortSidecars(value));
  }

  void setOnConflict(ConflictPolicy policy) {
    if (state.busy) return;
    state = state.copyWith(onConflict: policy);
    unawaited(
      ref
          .read(prefsServiceProvider)
          .setSortKeepBoth(policy == ConflictPolicy.keepBoth),
    );
  }

  /// Works out what a sort would do. Only the newest request counts.
  Future<void> _refreshPlan() async {
    final generation = ++_planGeneration;
    bool stale() => generation != _planGeneration || !ref.mounted;
    if (stale()) return;
    final input = state.inputPath;
    if (input == null) return;
    state = state.copyWith(plan: null, planning: true);
    try {
      await ref.read(folderAccessProvider).restore(input);
      final plan = await planSort(
        input: Directory(input),
        output: Directory(state.outputPath ?? input),
      );
      if (stale()) return;
      state = state.copyWith(plan: plan, planning: false);
    } on FileSystemException {
      if (stale()) return;
      state = state.copyWith(planning: false);
      _fail(
        'This folder can’t be read. It may have been moved, or its drive may '
        'be disconnected.',
      );
    }
  }

  void _fail(String message) =>
      state = state.copyWith(phase: SortPhase.error, message: message);

  // ---- Sorting -------------------------------------------------------------

  Future<void> start() async {
    if (state.busy) return;
    final inputPath = state.inputPath;
    if (inputPath == null) return _fail('Choose a photo folder first.');

    _cancelRequested = false;
    // A plan still being worked out would describe files on the move.
    _planGeneration++;
    state = state.copyWith(
      phase: SortPhase.sorting,
      planning: false,
      progress: null,
      result: null,
      undo: null,
      message: null,
    );

    try {
      final result = await sortPhotos(
        input: Directory(inputPath),
        output: Directory(state.outputPath ?? inputPath),
        includeSidecars: state.includeSidecars,
        onConflict: state.onConflict,
        onProgress: _throttledProgress().add,
        shouldCancel: () => _cancelRequested,
      );
      if (!ref.mounted) return;

      final handled = result.photoCount + result.skipped;
      state = state.copyWith(
        phase: result.cancelled
            ? SortPhase.cancelled
            : handled == 0 && result.failures.isEmpty
                ? SortPhase.empty
                : SortPhase.done,
        result: result,
        progress: null,
        message: result.cancelled
            ? 'Stopped after $handled of ${result.total} photos. '
                'Photos already sorted stay where they are.'
            : handled == 0 && result.failures.isEmpty
                ? 'There are no RAW or JPG photos directly inside this folder.'
                : null,
      );
      await _refreshReview();
    } on FileSystemException catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(progress: null);
      _fail(
        'The sort could not run. ${e.osError?.message ?? e.message}'
        '${e.path == null ? '' : ': ${e.path}'}',
      );
    }
  }

  /// Stops after the file being processed.
  void cancel() => _cancelRequested = true;

  /// Puts the files of the last sort back where they were.
  Future<void> undo() async {
    final result = state.result;
    if (state.busy || result == null || !result.canUndo) return;

    state = state.copyWith(phase: SortPhase.undoing, progress: null);
    final undo = await undoSort(
      result,
      onProgress: _throttledProgress().add,
    );
    if (!ref.mounted) return;
    state = state.copyWith(
      phase: SortPhase.undone,
      progress: null,
      result: null,
      undo: undo,
      message: null,
    );
    await _refreshReview();
    if (ref.mounted) await _refreshPlan();
  }

  /// Clears the result and lets the person choose another folder.
  void startOver() {
    if (state.busy) return;
    _planGeneration++;
    state = SortUiState(
      includeSidecars: state.includeSidecars,
      onConflict: state.onConflict,
    );
  }

  ProgressThrottle _throttledProgress() => ProgressThrottle((progress) {
        if (ref.mounted) state = state.copyWith(progress: progress);
      });

  /// The review screen may have the folder open whose files just moved.
  Future<void> _refreshReview() async {
    final open = ref.read(cullControllerProvider).dir?.path;
    if (open != null && (open == state.inputPath || open == state.outputPath)) {
      await ref.read(cullControllerProvider.notifier).reload();
    }
  }
}

final sortControllerProvider =
    NotifierProvider<SortController, SortUiState>(SortController.new);
