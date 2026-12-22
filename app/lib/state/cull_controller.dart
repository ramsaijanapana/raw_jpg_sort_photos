import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/cull_session.dart';
import '../core/models.dart';
import '../core/scanner.dart';
import '../services/folder_access_service.dart';
import '../services/prefs_service.dart';
import 'preview_cache.dart';

export 'preview_cache.dart';

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

/// Which photos the review screen shows.
enum CullFilter { all, undecided, keep, skip }

/// One large photo, or all of them as a contact sheet.
enum ReviewLayout { single, sheet }

class CullState {
  CullState({
    this.dir,
    this.pairs = const [],
    this.flags = const {},
    this.index = 0,
    this.source = PhotoSource.jpg,
    this.filter = CullFilter.all,
    this.layout = ReviewLayout.single,
    this.canUndo = false,
    this.loading = false,
    this.error,
    this.notice,
    this.saveFailed = false,
  });

  /// The open folder, or null when none is.
  final Directory? dir;

  /// Every photo in the folder, whatever the filter.
  final List<PhotoPair> pairs;

  /// Decisions by [PhotoPair.id]. Undecided photos are absent. May hold
  /// entries for photos that are no longer in the folder.
  final Map<String, CullFlag> flags;

  /// The current photo, as an index into [pairs].
  final int index;

  final PhotoSource source;
  final CullFilter filter;
  final ReviewLayout layout;
  final bool canUndo;
  final bool loading;

  /// Why the last folder could not be opened. [dir] still names the folder
  /// that was open before, if there was one.
  final String? error;

  /// Something worth telling the person once, such as recovered decisions.
  final String? notice;

  /// True while decisions cannot be written to the folder.
  final bool saveFailed;

  CullState copyWith({
    Object? dir = _sentinel,
    List<PhotoPair>? pairs,
    Map<String, CullFlag>? flags,
    int? index,
    PhotoSource? source,
    CullFilter? filter,
    ReviewLayout? layout,
    bool? canUndo,
    bool? loading,
    Object? error = _sentinel,
    Object? notice = _sentinel,
    bool? saveFailed,
  }) {
    return CullState(
      dir: dir == _sentinel ? this.dir : dir as Directory?,
      pairs: pairs ?? this.pairs,
      flags: flags ?? this.flags,
      index: index ?? this.index,
      source: source ?? this.source,
      filter: filter ?? this.filter,
      layout: layout ?? this.layout,
      canUndo: canUndo ?? this.canUndo,
      loading: loading ?? this.loading,
      error: error == _sentinel ? this.error : error as String?,
      notice: notice == _sentinel ? this.notice : notice as String?,
      saveFailed: saveFailed ?? this.saveFailed,
    );
  }

  static const _sentinel = Object();

  // ---- Derived -------------------------------------------------------------

  PhotoPair? get currentPair =>
      pairs.isNotEmpty && index < pairs.length ? pairs[index] : null;

  CullFlag flagOf(PhotoPair photo) => flags[photo.id] ?? CullFlag.undecided;

  /// Counted over the photos that are here, so decisions left behind by
  /// deleted photos never skew the totals.
  late final int keptCount = _count(CullFlag.keep);
  late final int skipCount = _count(CullFlag.skip);
  int get decidedCount => keptCount + skipCount;
  int get undecidedCount => pairs.length - decidedCount;

  int _count(CullFlag flag) =>
      pairs.where((photo) => flagOf(photo) == flag).length;

  int countFor(CullFilter filter) => switch (filter) {
        CullFilter.all => pairs.length,
        CullFilter.undecided => undecidedCount,
        CullFilter.keep => keptCount,
        CullFilter.skip => skipCount,
      };

  bool matchesFilter(PhotoPair photo) => switch (filter) {
        CullFilter.all => true,
        CullFilter.undecided => flagOf(photo) == CullFlag.undecided,
        CullFilter.keep => flagOf(photo) == CullFlag.keep,
        CullFilter.skip => flagOf(photo) == CullFlag.skip,
      };

  /// Indexes into [pairs] of the photos that pass the filter, in order.
  ///
  /// The current photo may be missing from it: deciding on a photo can take
  /// it out of the filter while it is still on screen.
  late final List<int> visible = [
    for (var i = 0; i < pairs.length; i++)
      if (matchesFilter(pairs[i])) i,
  ];

  /// The nearest visible photo after (or before) [from], or null.
  int? nextVisible(int from, {bool forward = true}) {
    if (forward) {
      for (final i in visible) {
        if (i > from) return i;
      }
    } else {
      for (final i in visible.reversed) {
        if (i < from) return i;
      }
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Controller
// ---------------------------------------------------------------------------

/// How long a decision stays on screen before the next photo appears.
const advanceDelay = Duration(milliseconds: 120);

const _maxUndo = 200;

class CullController extends Notifier<CullState> {
  Timer? _advanceTimer;
  int _openGeneration = 0;
  SessionWriter? _writer;

  final List<({String id, CullFlag previous})> _undoStack = [];

  @override
  CullState build() {
    ref.onDispose(() => _advanceTimer?.cancel());
    return CullState(
      layout: ref.read(prefsServiceProvider).contactSheet
          ? ReviewLayout.sheet
          : ReviewLayout.single,
    );
  }

  // ---- Opening -------------------------------------------------------------

  /// Opens the folder at [path] and goes to its first undecided photo.
  Future<void> openFolder(String path) => _open(path);

  /// Reads the open folder again, staying on the current photo. Used after
  /// its files were moved.
  Future<void> reload() async {
    final dir = state.dir;
    if (dir != null) await _open(dir.path, stayOn: state.currentPair?.id);
  }

  Future<void> _open(String path, {String? stayOn}) async {
    _advanceTimer?.cancel();
    final generation = ++_openGeneration;
    bool stale() => generation != _openGeneration || !ref.mounted;

    state = state.copyWith(loading: true, error: null, notice: null);

    final dir = Directory(path);
    final List<PhotoPair> pairs;
    final CullSession session;
    try {
      await ref.read(folderAccessProvider).restore(path);
      pairs = await scanPhotos(dir);
      session = await CullSession.load(dir);
    } catch (_) {
      if (stale()) return;
      state = state.copyWith(
        loading: false,
        error: 'This folder can’t be opened. It may have been moved, or its '
            'drive may be disconnected.',
      );
      return;
    }
    if (stale()) return;

    // Another card can hold different photos under the very same paths.
    ref.read(previewRepositoryProvider).clear();
    if (stayOn == null) _undoStack.clear();
    _writer = SessionWriter(dir);

    final flags = Map<String, CullFlag>.unmodifiable(session.flags);
    var index = stayOn == null
        ? pairs.indexWhere((photo) => !flags.containsKey(photo.id))
        : pairs.indexWhere((photo) => photo.id == stayOn);
    if (index < 0) index = 0;

    state = state.copyWith(
      dir: dir,
      pairs: List.unmodifiable(pairs),
      flags: flags,
      index: index,
      filter: stayOn == null ? CullFilter.all : null,
      canUndo: _undoStack.isNotEmpty,
      loading: false,
      notice: session.loadIssue,
      saveFailed: false,
    );

    try {
      await ref.read(prefsServiceProvider).setLastCullDir(path);
    } catch (_) {
      // Not being able to offer "Resume" next time is no reason to fail.
    }
  }

  void dismissNotice() => state = state.copyWith(notice: null, error: null);

  // ---- Looking around ------------------------------------------------------

  /// Goes to the photo at [index] in [CullState.pairs].
  void goto(int index) {
    _advanceTimer?.cancel();
    if (state.pairs.isEmpty) return;
    state = state.copyWith(index: index.clamp(0, state.pairs.length - 1));
  }

  /// Moves [delta] photos along those that pass the filter, stopping at
  /// either end.
  void nav(int delta) {
    var target = state.index;
    for (var step = 0; step < delta.abs(); step++) {
      final next = state.nextVisible(target, forward: delta > 0);
      if (next == null) break;
      target = next;
    }
    goto(target);
  }

  void first() => goto(state.visible.firstOrNull ?? state.index);

  void last() => goto(state.visible.lastOrNull ?? state.index);

  /// Shows only the photos matching [filter], moving to the nearest one when
  /// the current photo is not among them.
  void setFilter(CullFilter filter) {
    _advanceTimer?.cancel();
    final next = state.copyWith(filter: filter);
    final current = next.currentPair;
    state = current == null || next.matchesFilter(current)
        ? next
        : next.copyWith(
            index: next.nextVisible(next.index) ??
                next.nextVisible(next.index, forward: false),
          );
  }

  void setLayout(ReviewLayout layout) {
    if (layout == state.layout) return;
    state = state.copyWith(layout: layout);
    unawaited(
      ref
          .read(prefsServiceProvider)
          .setContactSheet(layout == ReviewLayout.sheet),
    );
  }

  void setSource(PhotoSource source) => state = state.copyWith(source: source);

  void toggleSource() => setSource(
        state.source == PhotoSource.jpg ? PhotoSource.raw : PhotoSource.jpg,
      );

  // ---- Deciding ------------------------------------------------------------

  /// Keeps the current photo, then moves on. Completes once it is saved.
  Future<void> keep() => _decide(CullFlag.keep);

  /// Skips the current photo, then moves on. Completes once it is saved.
  Future<void> skip() => _decide(CullFlag.skip);

  /// Clears the decision on the current photo and stays on it.
  Future<void> unflag() {
    _advanceTimer?.cancel();
    return _setFlag(state.currentPair, CullFlag.undecided);
  }

  /// Sets the decision for the photo at [index] without going to it.
  Future<void> setFlagAt(int index, CullFlag flag) =>
      _setFlag(state.pairs.elementAtOrNull(index), flag);

  /// Takes back the last decision and returns to its photo.
  Future<void> undo() async {
    // An auto-advance still pending from the decision being undone must not
    // fire after going back.
    _advanceTimer?.cancel();
    if (_undoStack.isEmpty) return;
    final entry = _undoStack.removeLast();
    final index = state.pairs.indexWhere((photo) => photo.id == entry.id);

    state = state.copyWith(
      flags: _withFlag(entry.id, entry.previous),
      index: index < 0 ? null : index,
      canUndo: _undoStack.isNotEmpty,
    );
    await _save();
  }

  Future<void> _decide(CullFlag flag) {
    final saved = _setFlag(state.currentPair, flag);
    // Scheduled now, not once the save finishes: on a slow card that could be
    // after the person has moved on, and would skip a photo.
    _scheduleAdvance();
    return saved;
  }

  Future<void> _setFlag(PhotoPair? photo, CullFlag flag) async {
    if (photo == null) return;
    final previous = state.flagOf(photo);
    if (previous == flag) return;

    _undoStack.add((id: photo.id, previous: previous));
    if (_undoStack.length > _maxUndo) _undoStack.removeAt(0);
    state = state.copyWith(flags: _withFlag(photo.id, flag), canUndo: true);
    await _save();
  }

  Map<String, CullFlag> _withFlag(String id, CullFlag flag) {
    final flags = Map<String, CullFlag>.of(state.flags);
    if (flag == CullFlag.undecided) {
      flags.remove(id);
    } else {
      flags[id] = flag;
    }
    return Map.unmodifiable(flags);
  }

  Future<void> _save() async {
    final writer = _writer;
    if (writer == null) return;
    final saved = await writer.write(state.flags);
    // Ignore the outcome if another folder was opened meanwhile.
    if (!ref.mounted || writer != _writer) return;
    if (state.saveFailed == saved) state = state.copyWith(saveFailed: !saved);
  }

  void _scheduleAdvance() {
    // Restarting the timer means a burst of input advances only once.
    _advanceTimer?.cancel();
    _advanceTimer = Timer(advanceDelay, () {
      final next = _afterDeciding(state);
      if (next != null) goto(next);
    });
  }

  /// Where to go after a decision. While looking through kept or skipped
  /// photos that is simply the next one; otherwise the next undecided one.
  static int? _afterDeciding(CullState s) {
    switch (s.filter) {
      case CullFilter.keep || CullFilter.skip:
        return s.nextVisible(s.index);
      case CullFilter.undecided:
        return s.nextVisible(s.index) ?? s.visible.firstOrNull;
      case CullFilter.all:
        // Stay put at the end rather than jumping back to an earlier gap.
        for (var i = s.index + 1; i < s.pairs.length; i++) {
          if (s.flagOf(s.pairs[i]) == CullFlag.undecided) return i;
        }
        return null;
    }
  }
}

final cullControllerProvider =
    NotifierProvider<CullController, CullState>(CullController.new);
