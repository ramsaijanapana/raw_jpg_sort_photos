import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/sorter.dart';
import '../services/file_pick_service.dart';
import '../services/folder_access_service.dart';
import '../services/prefs_service.dart';
import 'cull_controller.dart';
import 'progress_throttle.dart';
import 'sort_runs.dart';

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

enum SortPhase {
  idle,

  /// The chosen folders can't be used at the moment.
  error,
  sorting,
  done,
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
    this.notice,
    this.includeSidecars = true,
    this.onConflict = ConflictPolicy.skip,
  });

  final SortPhase phase;
  final String? inputPath;

  /// Null means "in the same folder", which moves files instead of copying.
  final String? outputPath;

  /// What pressing the button would do. Null until it has been worked out.
  final SortPlan? plan;

  /// Whether [plan] is being worked out, and what it says may not hold.
  final bool planning;

  final SortProgress? progress;

  /// What the sort did, cancelled or not. When it was started again to deal
  /// with what was left, everything that was done since the folders were
  /// chosen. Stays while a sort is running that will add to it.
  final SortResult? result;

  /// Set when [phase] is undone.
  final UndoResult? undo;

  /// Why the folders can't be used. Set when [phase] is error.
  final String? message;

  /// Why the last thing the person asked for did not work. Has nothing to do
  /// with what else is on the screen, and goes with the next thing they do.
  final String? notice;

  final bool includeSidecars;
  final ConflictPolicy onConflict;

  bool get busy => phase == SortPhase.sorting || phase == SortPhase.undoing;

  /// True when files will be moved rather than copied.
  bool get movesFiles => outputPath == null;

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
    Object? notice = _sentinel,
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
      notice: notice == _sentinel ? this.notice : notice as String?,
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

  /// How often a sort was started or taken back. The windows for choosing a
  /// folder keep nobody from doing that, and an answer from before would take
  /// the report and Undo away.
  int _runGeneration = 0;

  /// How [SortUiState.result] came about.
  SortRuns? _runs;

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
    if (await _pick('Choose photo folder') case final path?) {
      await setInput(path);
    }
  }

  /// Takes a folder that was dropped on the window.
  Future<void> dropInput(String path) async {
    if (state.busy) return;
    final generation = _runGeneration;
    bool isLate() => generation != _runGeneration || !ref.mounted;
    final checked = await FilePickService.checkFolder(path);
    if (isLate() || _accept(checked) == null) return;
    await ref.read(folderAccessProvider).remember(path);
    if (!isLate()) await setInput(path);
  }

  /// Sets the folder to sort, remembers it, and starts working out a plan.
  Future<void> setInput(String path) async {
    if (state.busy) return;
    _use(path, null);
    try {
      await ref.read(prefsServiceProvider).setLastSortInput(path);
    } catch (_) {
      // Prefs failure is non-fatal.
    }
  }

  Future<void> pickOutput() async {
    final path = await _pick('Choose output folder');
    if (path == null) return;
    final input = state.inputPath;
    if (input == null) return;
    // To sort a folder into itself is to sort within it.
    _use(input, isSameFolder(Directory(input), Directory(path)) ? null : path);
  }

  /// Goes back to sorting within the chosen folder.
  void clearOutput() {
    final input = state.inputPath;
    if (!state.busy && input != null) _use(input, null);
  }

  void _use(String input, String? output) {
    state = state.copyWith(
      phase: SortPhase.idle,
      inputPath: input,
      outputPath: output,
      // Stays in view until the new one is there, but says nothing about
      // another folder.
      plan: input == state.inputPath ? state.plan : null,
      result: null,
      undo: null,
      message: null,
    );
    unawaited(_refreshPlan());
  }

  /// Lets the person choose a folder. Null when there is nothing to do.
  Future<String?> _pick(String title) async {
    if (state.busy) return null;
    final generation = _runGeneration;
    final picked =
        await ref.read(filePickServiceProvider).pickDirectory(title: title);
    if (generation != _runGeneration || !ref.mounted) return null;
    return _accept(picked);
  }

  /// The folder that was picked, or null, with a notice if it can't be used.
  String? _accept(PickResult picked) {
    if (picked.warning case final warning?) {
      state = state.copyWith(notice: warning);
    }
    return picked.path;
  }

  void setIncludeSidecars(bool value) {
    if (state.busy) return;
    state = state.copyWith(includeSidecars: value, notice: null);
    unawaited(ref.read(prefsServiceProvider).setSortSidecars(value));
  }

  void setOnConflict(ConflictPolicy policy) {
    if (state.busy) return;
    state = state.copyWith(onConflict: policy, notice: null);
    unawaited(
      ref
          .read(prefsServiceProvider)
          .setSortKeepBoth(policy == ConflictPolicy.keepBoth),
    );
  }

  void dismissNotice() => state = state.copyWith(notice: null);

  // ---- Looking ahead -------------------------------------------------------

  /// Reads the folder again, which may have changed since, and keeps all that
  /// was chosen. Leaves a sort and its report alone.
  Future<void> refresh() async {
    if (state.busy || state.result != null) return;
    await _refreshPlan(quietly: state.plan != null);
  }

  /// Works out what a sort would do. Only the newest request counts.
  ///
  /// Unless this happens [quietly], somebody is waiting for the answer.
  Future<void> _refreshPlan({bool quietly = false}) async {
    if (!ref.mounted) return;
    final input = state.inputPath;
    if (input == null) return;
    final generation = ++_planGeneration;
    bool stale() => generation != _planGeneration || !ref.mounted;
    if (!quietly) state = state.copyWith(planning: true, notice: null);
    try {
      await ref.read(folderAccessProvider).restore(input);
      await _expectOutput();
      final plan = await planSort(
        input: Directory(input),
        output: Directory(state.outputPath ?? input),
      );
      if (stale()) return;
      state = state.copyWith(
        phase: state.phase == SortPhase.error ? SortPhase.idle : null,
        plan: plan,
        planning: false,
        message: null,
      );
    } on FileSystemException catch (e) {
      if (!stale()) _giveUpOnFolders(e);
    }
  }

  /// Makes sure that the folder for the copies is still there.
  ///
  /// The sort would create it anew. That could be on the wrong drive, and
  /// nobody would look for photos there.
  Future<void> _expectOutput() async {
    final output = state.outputPath;
    if (output != null && !await Directory(output).exists()) {
      throw FileSystemException('Not there', output);
    }
  }

  void _giveUpOnFolders(FileSystemException e) => state = state.copyWith(
        phase: SortPhase.error,
        plan: null,
        planning: false,
        progress: null,
        message: _explain(e),
      );

  /// Says which of the folders can’t be used, and what the reason may be.
  String _explain(FileSystemException e) {
    final output = state.outputPath;
    final what = output == null || p.equals(e.path ?? '', state.inputPath!)
        ? 'This folder can’t be read'
        : '“${p.basename(output)}” can’t be used';
    return '$what. It may have been moved, or its drive may be disconnected.';
  }

  // ---- Sorting -------------------------------------------------------------

  /// Sorts the folder, or carries on with what the last sort left. This time
  /// with [onConflict] and [includeSidecars], if given, instead of what is set.
  Future<void> start({
    ConflictPolicy? onConflict,
    bool? includeSidecars,
  }) async {
    final input = state.inputPath;
    if (state.busy || input == null) return;

    _cancelRequested = false;
    _runGeneration++;
    // A plan still being worked out would describe files on the move.
    _planGeneration++;
    final before = state.copyWith(planning: false, notice: null);
    state = before.copyWith(
      phase: SortPhase.sorting,
      progress: null,
      undo: null,
      message: null,
    );

    final reached = <String>{};
    final progress = _throttledProgress();
    final SortResult result;
    try {
      await _expectOutput();
      result = await sortPhotos(
        input: Directory(input),
        output: Directory(state.outputPath ?? input),
        includeSidecars: includeSidecars ?? state.includeSidecars,
        onConflict: onConflict ?? state.onConflict,
        onProgress: (update) {
          reached.add(update.fileName);
          progress.add(update);
        },
        shouldCancel: () => _cancelRequested,
      );
    } on FileSystemException catch (e) {
      if (!ref.mounted) return;
      if (before.result == null) return _giveUpOnFolders(e);
      // Whatever was done before is still true, and can still be undone.
      state = before.copyWith(notice: _explain(e));
      return;
    }
    if (!ref.mounted) return;

    final earlier = before.result == null ? null : _runs;
    if (result.isEmpty && earlier == null) {
      // The photos went away since the plan was made.
      state = before.copyWith(phase: SortPhase.idle, undo: null);
      return _refreshPlan();
    }
    final notice = earlier != null &&
            !result.cancelled &&
            result.total < earlier.photosLeft
        ? 'Some photos that were still in “${p.basename(input)}” are no longer '
            'there.'
        : null;
    if (result.isEmpty) {
      // Not that the report is taken to mean that everything is done.
      state = before.copyWith(notice: notice);
      return;
    }
    final runs = earlier?.followedBy(result, reached) ??
        SortRuns(result, reached);
    _runs = runs;
    state = state.copyWith(
      phase: result.cancelled ? SortPhase.cancelled : SortPhase.done,
      result: runs.result,
      progress: null,
      notice: notice,
    );
    await _tellReview(result.moves);
  }

  /// Stops after the photo being processed.
  void cancel() => _cancelRequested = true;

  /// Puts the files that were sorted back where they were.
  Future<void> undo() async {
    final result = state.result;
    if (state.busy || result == null || !result.canUndo) return;

    _runGeneration++;
    final before = state.copyWith(notice: null);
    state = before.copyWith(phase: SortPhase.undoing, progress: null);
    final UndoResult undo;
    try {
      undo = await undoSort(result, onProgress: _throttledProgress().add);
    } on FileSystemException catch (e) {
      if (ref.mounted) state = before.copyWith(notice: _explain(e));
      return;
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      phase: SortPhase.undone,
      progress: null,
      result: null,
      undo: undo,
    );
    final left = {for (final failure in undo.failures) failure.path};
    await Future.wait([
      _refreshPlan(),
      _tellReview([
        for (final move in result.moves)
          if (!left.contains(move.to)) FileMove(from: move.to, to: move.from),
      ]),
    ]);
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

  /// Completes once Review knows where the last sort has put the photos.
  Future<void> get toldReview => _toldReview;
  Future<void> _toldReview = Future.value();

  /// Review may show some of the photos that were moved, or the folder that
  /// they were copied to.
  Future<void> _tellReview(List<FileMove> moves) => _toldReview = ref
      .read(cullControllerProvider.notifier)
      .catchUp(state.outputPath ?? state.inputPath!, moves: moves);
}

final sortControllerProvider =
    NotifierProvider<SortController, SortUiState>(SortController.new);
