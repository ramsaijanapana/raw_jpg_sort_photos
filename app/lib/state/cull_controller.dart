import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/cull_session.dart';
import '../core/known_folder.dart';
import '../core/models.dart';
import '../core/scanner.dart';
import '../services/folder_access_service.dart';
import '../services/prefs_service.dart';
import 'folder_paths.dart';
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

  /// The reading of a folder that was asked for last.
  Future<void> _opening = Future.value();

  SessionWriter? _writer;

  /// The decisions in the file, as far as is known. These are the very same
  /// object as those on the screen when there is nothing left to save.
  Map<String, CullFlag> _saved = const {};

  /// The photos decided on since the file was last asked for.
  final _decidedSince = <String>{};

  /// Where the app has moved photos since they were read, by where they were
  /// then. Relative to the open folder, both of them.
  final _moved = <String, String>{};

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
  ///
  /// Decisions that could not be saved are lost, so ask first.
  Future<void> openFolder(String path) => _opening = _open(path);

  /// Reads the open folder again, staying on the current photo.
  ///
  /// Decisions that could not be saved are lost, so ask first.
  Future<void> reload() async {
    final dir = state.dir;
    if (dir != null) await (_opening = _open(dir.path, stay: true));
  }

  /// Reads the open folder again if photos were brought to [folder], or were
  /// moved within it by [moves], and that concerns any that are on show here.
  ///
  /// Decisions, undo and the current photo stay what they are, even if the
  /// photos go by other ids from now on.
  Future<void> catchUp(
    String folder, {
    List<FileMove> moves = const [],
  }) async {
    Directory? dir;
    bool isOpen;
    do {
      // A folder that is just being read may be read while photos move.
      while (state.loading) {
        await _opening;
        if (!ref.mounted) return;
      }
      dir = state.dir;
      if (dir == null || !await sharePhotos(dir.path, folder)) return;
      isOpen = await realPath(dir.path) == await realPath(folder);
      if (!ref.mounted) return;
      // Another folder can have been opened since the first question.
    } while (state.loading || state.dir != dir);

    if (isOpen) {
      // Relative to the folder, which can be open under another name.
      String placeOf(String path) => p.relative(path, from: folder);
      final places = {
        for (final move in moves) placeOf(move.from): placeOf(move.to),
      };
      // They can have been moved before, without having been read since.
      _moved.updateAll((_, place) => places[place] ?? place);
      places.forEach((from, to) => _moved.putIfAbsent(from, () => to));
    }
    await (_opening = _open(dir.path, stay: true, isAsked: false));
  }

  /// Reads the folder at [path], and stays on the current photo if [stay].
  ///
  /// [isAsked] is false when nobody has asked for that, but the app itself has
  /// changed the open folder. Then nothing is given up that is not saved yet.
  Future<void> _open(
    String path, {
    bool stay = false,
    bool isAsked = true,
  }) async {
    final generation = ++_openGeneration;
    bool stale() => generation != _openGeneration || !ref.mounted;

    final givenUp = isAsked && state.saveFailed ? state.flags : null;
    state = isAsked
        ? state.copyWith(loading: true, error: null, notice: null)
        : state.copyWith(loading: true);

    final isSamePath = state.dir != null && p.equals(state.dir!.path, path);
    final dir = isSamePath ? state.dir! : Directory(path);
    final bool again;
    List<PhotoPair> pairs;
    CullSession session;
    SessionWriter writer;
    try {
      await ref.read(folderAccessProvider).restore(path);
      do {
        writer = SessionWriter(dir);
        pairs = await scanPhotos(dir);
        final photos = await KnownFolder.of(pairs);
        if (stale()) return;
        _decidedSince.clear();
        session = await writer.load(photos);
        // A sort that ends just now can have changed where the photos are, and
        // what the ids in the file mean.
      } while (writer.isOutdated);
      // Another card can hold different photos under the very same paths.
      again = isSamePath && await _look() != FolderFate.replaced;
    } catch (_) {
      if (stale()) return;
      state = state.copyWith(
        loading: false,
        error: '“${p.basename(path)}” can’t be opened. It may have been moved, '
            'or its drive may be disconnected.',
      );
      return;
    }
    if (stale()) return;

    final before = state;
    final known = givenUp ?? _saved;
    final newIds = again ? _newIdsIn(pairs) : const <String, String>{};
    // Ids under which the file still has the decision on a photo that goes by
    // another one now. The app changes them there after a sort, as long as it
    // knows which photo is meant.
    bool isMissing(String id) =>
        before.flags[id] != null && session.flags[newIds[id]] == null;
    final oldIds = {
      for (final MapEntry(key: id, value: newId) in newIds.entries)
        if (id != newId &&
            (_writer!.isUnderOldId(id) ||
                isMissing(id) && session.flags[id] == before.flags[id]))
          id,
    };
    // The file counts, since decisions can also have been made elsewhere. The
    // screen only counts for what the file does not have yet, or not in the
    // right place.
    final newer = {
      for (final MapEntry(key: id, value: newId) in newIds.entries)
        if (_decidedSince.contains(id) ||
            before.flags[id] != known[id] ||
            oldIds.contains(id) ||
            oldIds.contains(newId) ||
            id != newId && isMissing(id))
          id: newId,
    };
    final flags = Map.of(session.flags);
    oldIds.followedBy(newer.values).forEach(flags.remove);
    newer.forEach((id, newId) {
      if (before.flags[id] case final flag?) flags[newId] = flag;
    });
    final isLost = !again &&
        !identical(before.flags, known) &&
        (before.saveFailed || isSamePath);

    final undoable = [
      for (final (:id, :previous) in _undoStack)
        if (newIds[id] case final newId?) (id: newId, previous: previous),
    ];
    _undoStack
      ..clear()
      ..addAll(undoable);
    _moved.clear();

    final stays = stay && again;
    // A decision on the last photo must not lead past the first one here.
    if (!stays) _advanceTimer?.cancel();
    ref.read(previewRepositoryProvider).clear();
    // The last writer can still be busy with decisions under the old ids.
    _writer = writer..distrust(newer.keys.followedBy(newer.values));
    state = state.copyWith(
      dir: dir,
      pairs: List.unmodifiable(pairs),
      flags: Map.unmodifiable(flags),
      index: stays
          ? _whereToStay(before, pairs, newIds)
          : _firstOf(pairs, (photo) => !flags.containsKey(photo.id)),
      filter: stays ? null : CullFilter.all,
      canUndo: _undoStack.isNotEmpty,
      loading: false,
      notice: session.loadIssue ??
          (isLost ? _notSavedIn(before.dir!) : before.notice),
      saveFailed: newer.isEmpty ? false : null,
    );
    _saved = newer.isEmpty ? state.flags : session.flags;
    if (newer.isNotEmpty) await _save();

    try {
      await ref.read(prefsServiceProvider).setLastCullDir(path);
    } catch (_) {
      // Not being able to offer "Resume" next time is no reason to fail.
    }
  }

  static String _notSavedIn(Directory folder) =>
      'Your latest decisions in “${p.basename(folder.path)}” could not be '
      'saved.';

  /// The ids that the photos on show have among those that are there [now], by
  /// their old ones. Without those that are gone.
  Map<String, String> _newIdsIn(List<PhotoPair> now) {
    final newIds = <String, String>{};
    recognizePhotos(now, before: state.pairs, placeOf: _placeNow)
        .forEach((photo, same) => newIds.putIfAbsent(same.id, () => photo.id));
    return newIds;
  }

  /// Where the photo file is now that was at [path] when the folder was read.
  String _placeNow(String path) {
    final folder = state.dir!.path;
    final place = p.relative(path, from: folder);
    return p.join(folder, _moved[place] ?? place);
  }

  /// The photo that was on the screen, or if it is gone, the nearest one.
  static int _whereToStay(
    CullState before,
    List<PhotoPair> after,
    Map<String, String> newIds,
  ) {
    final nearest = before.pairs
        .skip(before.index)
        .followedBy(before.pairs.take(before.index).toList().reversed);
    final id = nearest.map((photo) => newIds[photo.id]).nonNulls.firstOrNull;
    return _firstOf(after, (photo) => photo.id == id);
  }

  static int _firstOf(List<PhotoPair> photos, bool Function(PhotoPair) test) {
    final index = photos.indexWhere(test);
    return index < 0 ? 0 : index;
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
    _decidedSince.add(id);
    final flags = Map<String, CullFlag>.of(state.flags);
    if (flag == CullFlag.undecided) {
      flags.remove(id);
    } else {
      flags[id] = flag;
    }
    return Map.unmodifiable(flags);
  }

  // ---- Saving --------------------------------------------------------------

  /// Saves what is not saved yet. Completes with false when there still are
  /// decisions that exist nowhere but on the screen.
  Future<bool> finishSaving() async {
    if (identical(state.flags, _saved)) return true;
    // Once a card was gone, nothing at all can be in its place, or another one.
    if (state.saveFailed && await _look() != FolderFate.same) return false;
    return ref.mounted && await _save();
  }

  /// Whether the open folder still has the photos on show, for all that can be
  /// told. It has not when another card is in the same place now.
  Future<bool> isStillThere() async =>
      state.dir == null || await _look() != FolderFate.replaced;

  /// What has become of the open folder since it was read.
  Future<FolderFate> _look() => _writer!.look(_placeNow);

  /// Returns whether it worked.
  Future<bool> _save() async {
    final writer = _writer;
    if (writer == null) return true;
    final flags = state.flags;
    final saved = await writer.write(flags);
    if (!ref.mounted) return saved;
    if (writer == _writer) {
      if (saved) _saved = flags;
      if (state.saveFailed == saved) state = state.copyWith(saveFailed: !saved);
    } else if (!saved && !p.equals(writer.folder.path, state.dir!.path)) {
      state = state.copyWith(notice: _notSavedIn(writer.folder));
    }
    return saved;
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
