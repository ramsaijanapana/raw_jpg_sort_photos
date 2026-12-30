import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'file_transfer.dart';
import 'known_folder.dart';
import 'models.dart';
import 'path_lock.dart';
import 'photo_names.dart';

/// File name used to persist cull session data. Backward-compatible with
/// the Python app's cull_session.json format.
const String cullSessionFileName = 'cull_session.json';

final _sessionFile = RegExp(r'^cull_session(\.damaged( \(\d+\))?)?\.json$');

/// Whether the app made the file called [name] for its decisions. That can also
/// be a damaged one that it kept.
bool isCullSessionFile(String name) => _sessionFile.hasMatch(name);

/// Manages per-folder cull decisions (keep/skip/undecided) for a set of
/// photos, by [PhotoPair.id].
///
/// Persisted as JSON: `{"id": "keep"|"skip"}`. Undecided photos are omitted
/// from the file. This matches the Python app's format exactly.
class CullSession {
  final Map<String, CullFlag> _flags;

  /// Set when the file was damaged: a sentence fit to show a person, saying
  /// what was recovered and, after [load], where the damaged file was kept.
  final String? loadIssue;

  /// Creates a session, copying [initial] so external mutations of the passed
  /// map do not leak into the session (and vice versa).
  CullSession([Map<String, CullFlag>? initial, this.loadIssue])
      : _flags = Map<String, CullFlag>.from(initial ?? const {});

  /// Read-only view of the current flags.
  Map<String, CullFlag> get flags => UnmodifiableMapView(_flags);

  /// Loads a [CullSession] from [folder]/cull_session.json.
  ///
  /// Returns an empty session if the file is missing. Of a damaged file, it
  /// recovers every decision that is still complete and keeps the rest under
  /// another name: see [loadIssue]. Decisions that are still being saved are
  /// waited for.
  ///
  /// Throws a [FileSystemException] when the file cannot be read or [folder]
  /// is gone. An empty session would replace the file with the next save.
  static Future<CullSession> load(Directory folder) =>
      _inTurn(folder, () async {
        var session = _parse(await _read(folder));
        if (session?.loadIssue != null) session = await session!._repair(folder);
        return session ?? CullSession();
      });

  /// Looks at the decisions in [folder], where nothing changes by that, not
  /// even a damaged file. Null when there is no file.
  ///
  /// Throws a [FileSystemException] like [load].
  static Future<CullSession?> peek(Directory folder) =>
      _inTurn(folder, () async => _parse(await _read(folder)));

  static File _fileIn(Directory folder) =>
      File(p.join(folder.path, cullSessionFileName));

  /// What is in the file in [folder], or null when there is none.
  static Future<Uint8List?> _read(Directory folder) async {
    try {
      return await _fileIn(folder).readAsBytes();
    } on PathNotFoundException {
      if (!await folder.exists()) rethrow;
      return null;
    }
  }

  /// The decisions in [bytes], which come from a file if there is one.
  static CullSession? _parse(Uint8List? bytes) {
    if (bytes == null) return null;
    try {
      if (jsonDecode(utf8.decode(bytes)) case final Map<String, dynamic> saved) {
        return CullSession({
          // Unknown values are silently ignored (treated as undecided)
          for (final MapEntry(key: id, :value) in saved.entries)
            id: ?_flagsByName[value],
        });
      }
    } on FormatException {
      // Damaged, like valid JSON of any other type.
    }
    return _recover(bytes);
  }

  static const _flagsByName = {'keep': CullFlag.keep, 'skip': CullFlag.skip};

  static final _decision =
      RegExp(r'"((?:[^"\\]|\\.)*)"\s*:\s*"(keep|skip)"', dotAll: true);

  /// Reads what is left in [bytes], which come from a damaged file.
  static CullSession _recover(Uint8List bytes) {
    final flags = <String, CullFlag>{};
    final text = utf8.decode(bytes, allowMalformed: true);
    for (final match in _decision.allMatches(text)) {
      try {
        final id = jsonDecode('"${match[1]}"') as String;
        // Of two decisions for a photo, the first is the newer one: what
        // follows is the rest of an older file that was not fully replaced.
        flags.putIfAbsent(id, () => _flagsByName[match[2]]!);
      } on FormatException {
        // It only looks like a decision.
      }
    }
    final count = '${flags.length}'
        .replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
    final found = switch (flags.length) {
      0 => 'and none of them could be recovered',
      1 => 'but 1 decision was recovered',
      _ => 'but $count decisions were recovered',
    };
    return CullSession(
      flags,
      'The saved decisions for this folder were damaged, $found.',
    );
  }

  /// Puts what was recovered from the damaged file in [folder] in its place,
  /// once a copy of the whole file is safe under another name.
  Future<CullSession> _repair(Directory folder) async {
    try {
      final copy = await _copyOf(_fileIn(folder));
      if (await _write(folder)) {
        final name = p.basename(copy.path);
        return CullSession(
          _flags,
          '$loadIssue The damaged file was kept as $name.',
        );
      }
      // It is still in its place, and would be copied again every time.
      await discardFile(copy);
    } on FileSystemException {
      // What was recovered counts all the same.
    }
    return this;
  }

  static Future<File> _copyOf(File file) async {
    for (var number = 0;; number++) {
      final name = numberedName('cull_session.damaged.json', number);
      final path = p.join(file.parent.path, name);
      if (await isTaken(path)) continue;
      await copyFile(file, path);
      return File(path);
    }
  }

  /// Saves the session to [folder]/cull_session.json.
  ///
  /// Only keep/skip flags are written; undecided entries are omitted. The new
  /// file replaces the old one in one step, so that whatever happens there is
  /// always a whole one. Never throws; returns false when the file could not
  /// be written.
  Future<bool> save(Directory folder) {
    final snapshot = CullSession(_flags);
    return _inTurn(folder, () => snapshot._write(folder));
  }

  /// Replaces the decisions in [folder] by what [change] makes of them, unless
  /// that is null. It is given null when there is no file.
  ///
  /// Starts over when somebody else has saved decisions in the meantime. They
  /// would be lost otherwise.
  ///
  /// Returns whether they could be written, and the [loadIssue] of a file that
  /// had to be repaired before. Throws a [FileSystemException] when they cannot
  /// be read.
  static Future<({bool saved, String? issue})> _update(
    Directory folder,
    Future<CullSession?> Function(CullSession? there) change,
  ) async {
    String? issue;
    while (true) {
      final before = await _read(folder);
      final there = _parse(before);
      final result = await change(there);
      if (result == null) return (saved: true, issue: issue);
      if (there?.loadIssue != null) {
        issue = (await there!._repair(folder)).loadIssue;
      }
      var isLatest = true;
      final saved = await result._write(
        folder,
        onlyIf: () async => isLatest = _same(before, await _read(folder)),
      );
      if (saved || isLatest) return (saved: saved, issue: issue);
    }
  }

  static bool _same(Uint8List? a, Uint8List? b) =>
      a == null || b == null ? a == b : latin1.decode(a) == latin1.decode(b);

  Future<bool> _write(
    Directory folder, {
    Future<bool> Function()? onlyIf,
  }) async {
    final json = _escapeNonAscii(
      jsonEncode({
        for (final MapEntry(key: id, value: flag) in _flags.entries)
          if (flag != CullFlag.undecided) id: flag.name,
      }),
    );
    final unfinished = File(temporaryPath(folder.path));
    var saved = false;
    try {
      await unfinished.writeAsString(json);
      await flushToDisk(unfinished.path, json.length);
      // The file can be open for a moment in another window, or in the program
      // that backs it up. Somebody may also have saved it after that.
      saved = await retryWhileInUse(orDenied: true, () async {
        if (onlyIf != null && !await onlyIf()) return false;
        await unfinished.rename(_fileIn(folder).path);
        return true;
      });
    } on FileSystemException {
      // On a drive that is full, write-protected or gone.
    }
    if (!saved) await discardFile(unfinished);
    return saved;
  }

  /// Makes [change] to the decisions in [folder], of which there are none when
  /// it has no file. It does not touch the file when nothing changes by that.
  ///
  /// Returns null, or a sentence that says what went wrong. Throws a
  /// [FileSystemException] when the decisions cannot be read.
  static Future<String?> change(
    Directory folder,
    Future<Map<String, CullFlag>> Function(Map<String, CullFlag> there) change,
  ) =>
      _inTurn(folder, () async {
        var isSame = false;
        final (:saved, :issue) = await _update(folder, (there) async {
          final before = CullSession(there?._flags);
          final after = CullSession(await change(before.flags));
          isSame = after._hasJust(before._flags);
          return isSame ? null : after;
        });
        if (!saved) return 'The decisions on some photos can’t be saved';
        if (!isSame) _changes[_keyOf(folder)] = _changesIn(folder) + 1;
        return issue;
      });

  /// Whether this has the decisions [flags] and no others.
  bool _hasJust(Map<String, CullFlag?> flags) =>
      flags.length == _flags.length &&
      _flags.entries.every((entry) => flags[entry.key] == entry.value);

  /// Python reads files in an encoding that depends on the system. In ASCII,
  /// they all agree.
  static String _escapeNonAscii(String json) => json.replaceAllMapped(
        RegExp(r'[^\x00-\x7f]'),
        (match) {
          final unit = match[0]!.codeUnitAt(0);
          return '\\u${unit.toRadixString(16).padLeft(4, '0')}';
        },
      );

  /// Returns the flag for the photo [id], defaulting to [CullFlag.undecided].
  CullFlag flagFor(String id) => _flags[id] ?? CullFlag.undecided;

  /// Sets the flag for the photo [id].
  void setFlag(String id, CullFlag flag) {
    if (flag == CullFlag.undecided) {
      _flags.remove(id);
    } else {
      _flags[id] = flag;
    }
  }

  @override
  String toString() => 'CullSession(${_flags.length} flags)';
}

/// Saves the decisions for one folder, one write at a time.
///
/// Decisions can arrive faster than a slow card can store them. Writes never
/// overlap, and while one is running only the newest snapshot is kept waiting.
///
/// Decisions that another window or computer has saved in the meantime stay in
/// the file. Of two on the same photo, the last one counts.
class SessionWriter {
  /// Create it before looking for the photos in [folder], see [isOutdated].
  SessionWriter(this.folder) : _changesBefore = _changesIn(folder);

  final Directory folder;
  final int _changesBefore;

  /// What the file says as far as is known here, from loading or saving it.
  /// Null for a photo of which that is not known.
  Map<String, CullFlag?> _known = const {};

  KnownFolder? _photos;
  CullSession? _newest;
  Future<bool>? _waiting;

  /// What was saved here since this is outdated.
  final _savedLate = <String>{};

  /// Loads the decisions that those to [write] build on.
  ///
  /// When the [photos] that are decided on are known, nothing is saved once
  /// those of another card are in their place.
  Future<CullSession> load([KnownFolder? photos]) async {
    final session = await CullSession.load(folder);
    _known = session.flags;
    _photos = photos;
    return session;
  }

  /// Whether the app has changed the ids in the file since this was created, as
  /// it does after a sort. Then the photos have to be looked for again.
  bool get isOutdated => _changesIn(folder) != _changesBefore;

  /// Whether the file has the decision on the photo that went by [id] still, or
  /// again, under that when the photo goes by another one by now.
  bool isUnderOldId(String id) => !isOutdated || _savedLate.contains(id);

  /// Makes sure that the decisions on the photos [ids] are written next time,
  /// whatever the file seems to say. Another writer may not be done yet.
  void distrust(Iterable<String> ids) =>
      _known = {..._known, for (final id in ids) id: null};

  /// What has become of the folder since [load]. [placeOf] gives the path that
  /// a photo should have by now, if the app has moved it.
  Future<FolderFate> look([String Function(String path)? placeOf]) =>
      _inTurn(folder, () async {
        CullSession? there;
        try {
          there = CullSession._parse(await CullSession._read(folder));
        } on FileSystemException {
          // The photos will tell.
        }
        return _fateOf(there, placeOf);
      });

  Future<FolderFate> _fateOf(
    CullSession? there, [
    String Function(String path)? placeOf,
  ]) async {
    // Another card hardly has the very same decisions. But somebody can have
    // edited every single photo.
    if (_known.isNotEmpty && (there?._hasJust(_known) ?? false)) {
      return FolderFate.same;
    }
    return await _photos?.look(placeOf) ?? FolderFate.same;
  }

  /// Saves [flags]. Completes with true once this snapshot, or a newer one,
  /// is safely on disk, and with false if that failed.
  ///
  /// [flags] have to build on what was loaded: a decision from there that is
  /// missing in them has been taken back.
  Future<bool> write(Map<String, CullFlag> flags) {
    _newest = CullSession(flags);
    return _waiting ??= _inTurn(folder, () {
      _waiting = null;
      return _writeChanges(_newest!);
    });
  }

  /// Saves what is not in the file yet, as far as is known. Whatever else is
  /// in there by now stays: this window knows nothing of it.
  Future<bool> _writeChanges(CullSession decisions) async {
    bool isKnown(String id, CullFlag flag) =>
        flag == (_known.containsKey(id) ? _known[id] : CullFlag.undecided);
    final written = <String>{};
    var wasDamaged = false;
    final bool saved;
    try {
      (:saved, issue: _) = await CullSession._update(folder, (there) async {
        if (await _fateOf(there) == FolderFate.replaced) {
          throw FileSystemException('Another card is there now', folder.path);
        }
        // What a lost or damaged file does not say is missing, not undecided.
        // A damaged one stays incomplete when it has been recovered.
        wasDamaged |= there?.loadIssue != null;
        final isWhole = there != null && !wasDamaged;
        final result = CullSession(there?._flags);
        for (final id in {..._known.keys, ...decisions._flags.keys}) {
          final flag = decisions.flagFor(id);
          if (isWhole && isKnown(id, flag)) continue;
          result.setFlag(id, flag);
          written.add(id);
        }
        final isSame = !wasDamaged && result._hasJust(there?._flags ?? const {});
        return isSame ? null : result;
      });
    } on FileSystemException {
      return false;
    }
    if (saved) {
      _known = decisions._flags;
      if (isOutdated) _savedLate.addAll(written);
    }
    return saved;
  }
}

/// How often the app has changed the ids in each folder. See
/// [SessionWriter.isOutdated].
final _changes = <String, int>{};

int _changesIn(Directory folder) => _changes[_keyOf(folder)] ?? 0;

/// The last thing asked for with the decisions of each folder.
final _lastTurns = <String, Future<void>>{};

String _keyOf(Directory folder) => p.canonicalize(folder.path);

/// Does [work] when everything asked for earlier with the decisions in
/// [folder] is done, and no other window works with them.
///
/// A folder can be opened again while its last decisions are still on their
/// way to a slow card.
Future<T> _inTurn<T>(Directory folder, Future<T> Function() work) {
  final key = _keyOf(folder);
  final result = Completer<T>();
  // In the root zone, because a turn must not depend on the zone of the one
  // before it. The clock of a widget test, for example, can stand still.
  Zone.root.run(() {
    _lastTurns[key] = (_lastTurns[key] ?? Future<void>.value())
        .then((_) => _alone(folder, work))
        .then(result.complete, onError: result.completeError);
  });
  return result.future;
}

Future<T> _alone<T>(Directory folder, Future<T> Function() work) async {
  final lock = await PathLock.of([p.join(folder.path, cullSessionFileName)]);
  try {
    return await work();
  } finally {
    lock?.release();
  }
}
