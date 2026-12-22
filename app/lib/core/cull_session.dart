import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'file_transfer.dart';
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

  /// Set when [load] found a damaged file: a sentence fit to show a person,
  /// saying what was recovered and where the damaged file was kept.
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
        final session = await _parse(await _read(folder), folder);
        _lastKnown[_keyOf(folder)] = CullSession(session?._flags);
        return session ?? CullSession();
      });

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

  /// The decisions in [bytes], which come from the file in [folder].
  static Future<CullSession?> _parse(Uint8List? bytes, Directory folder) async {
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
    return _recover(_fileIn(folder), bytes);
  }

  static const _flagsByName = {'keep': CullFlag.keep, 'skip': CullFlag.skip};

  static final _decision =
      RegExp(r'"((?:[^"\\]|\\.)*)"\s*:\s*"(keep|skip)"', dotAll: true);

  /// Reads what is left of the damaged [file] and puts it in its place, once a
  /// copy of the whole file is safe under another name.
  static Future<CullSession> _recover(File file, Uint8List bytes) async {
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
    final damaged = 'The saved decisions for this folder were damaged, $found.';
    try {
      final copy = await _copyOf(file);
      if (await CullSession(flags)._write(file.parent)) {
        final name = p.basename(copy.path);
        return CullSession(
          flags,
          '$damaged The damaged file was kept as $name.',
        );
      }
      // It is still in its place, and would be copied again every time.
      await copy.delete();
    } on FileSystemException {
      // What was recovered counts all the same.
    }
    return CullSession(flags, damaged);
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
    return _inTurn(folder, () async {
      final saved = await snapshot._write(folder);
      if (saved) _lastKnown[_keyOf(folder)] = snapshot;
      return saved;
    });
  }

  /// Saves what has changed in this session since the app last loaded or saved
  /// the decisions in [folder].
  ///
  /// Whatever else is in the file by now stays. Another window of the app may
  /// be open on the same folder, or another computer that shares the drive, and
  /// this session knows nothing of the decisions made there.
  Future<bool> _writeChanges(Directory folder) async {
    final known = _lastKnown[_keyOf(folder)] ?? CullSession();
    var wasDamaged = false;
    final bool saved;
    try {
      saved = await _update(folder, (there) {
        // What a lost or damaged file does not say is missing, not undecided.
        // A damaged one stays incomplete when it has been recovered.
        wasDamaged |= there?.loadIssue != null;
        final isWhole = there != null && !wasDamaged;
        final result = CullSession(there?._flags);
        for (final id in {...known._flags.keys, ..._flags.keys}) {
          final flag = flagFor(id);
          if (!isWhole || flag != known.flagFor(id)) result.setFlag(id, flag);
        }
        return result;
      });
    } on FileSystemException {
      return false;
    }
    if (saved) _lastKnown[_keyOf(folder)] = this;
    return saved;
  }

  /// Replaces the decisions in [folder] by what [change] makes of them, unless
  /// that is null. It is given null when there is no file.
  ///
  /// Starts over when somebody else has saved decisions in the meantime. They
  /// would be lost otherwise.
  ///
  /// Returns false when they could not be written, and throws a
  /// [FileSystemException] when they cannot be read.
  static Future<bool> _update(
    Directory folder,
    CullSession? Function(CullSession? there) change,
  ) async {
    while (true) {
      final before = await _read(folder);
      final result = change(await _parse(before, folder));
      if (result == null) return true;
      var isLatest = true;
      final written = await result._write(
        folder,
        onlyIf: () async => isLatest = _same(before, await _read(folder)),
      );
      if (written || isLatest) return written;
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
    try {
      await unfinished.writeAsString(json);
      await flushToDisk(unfinished.path, json.length);
      if (onlyIf == null || await onlyIf()) {
        await unfinished.rename(_fileIn(folder).path);
        return true;
      }
    } on FileSystemException {
      // On a drive that is full, write-protected or gone.
    }
    try {
      await unfinished.delete();
    } on FileSystemException {
      // Never created, or gone with the drive.
    }
    return false;
  }

  /// Stores the decisions in [folder] under new ids, if there are any. Then
  /// [findNewIds] has to give the new id of every photo whose id has changed,
  /// by the one it had before.
  ///
  /// Returns null, or a sentence that says what went wrong. Throws a
  /// [FileSystemException] when the decisions cannot be read.
  static Future<String?> changeIds(
    Directory folder,
    Future<Map<String, String>> Function() findNewIds,
  ) =>
      _inTurn(folder, () async {
        final type = await FileSystemEntity.type(_fileIn(folder).path);
        if (type == FileSystemEntityType.notFound) return null;
        final newIds = await findNewIds();
        if (newIds.isEmpty) return null;

        String? issue;
        final saved = await _update(folder, (there) {
          issue ??= there?.loadIssue;
          final before = there?._flags ?? const {};
          if (![...newIds.keys, ...newIds.values].any(before.containsKey)) {
            return null;
          }
          final result = CullSession(before);
          newIds.keys.forEach(result._flags.remove);
          newIds.forEach((id, newId) {
            result.setFlag(newId, before[id] ?? CullFlag.undecided);
          });
          return result;
        });
        return saved
            ? issue
            : 'The decisions on photos that share a name can’t be saved';
      });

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
  SessionWriter(this.folder);

  final Directory folder;

  CullSession? _newest;
  Future<bool>? _waiting;

  /// Saves [flags]. Completes with true once this snapshot, or a newer one,
  /// is safely on disk, and with false if that failed.
  ///
  /// [flags] have to build on what was last loaded from the folder: a decision
  /// from there that is missing in them has been taken back.
  Future<bool> write(Map<String, CullFlag> flags) {
    _newest = CullSession(flags);
    return _waiting ??= _inTurn(folder, () {
      _waiting = null;
      return _newest!._writeChanges(folder);
    });
  }
}

/// The decisions of each folder as the app last loaded or saved them.
final _lastKnown = <String, CullSession>{};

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
