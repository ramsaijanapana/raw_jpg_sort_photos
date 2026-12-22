import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'file_transfer.dart';
import 'models.dart';
import 'photo_names.dart';

/// File name used to persist cull session data. Backward-compatible with
/// the Python app's cull_session.json format.
const String cullSessionFileName = 'cull_session.json';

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
      _inTurn(folder, () => _read(folder));

  static Future<CullSession> _read(Directory folder) async {
    final file = File(p.join(folder.path, cullSessionFileName));
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on PathNotFoundException {
      if (!await folder.exists()) rethrow;
      return CullSession();
    }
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
    return _recover(file, bytes);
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
      final kept = await _keepCopy(file);
      await CullSession(flags)._write(file.parent);
      return CullSession(flags, '$damaged The damaged file was kept as $kept.');
    } on FileSystemException {
      return CullSession(flags, damaged);
    }
  }

  static Future<String> _keepCopy(File file) async {
    for (var number = 0;; number++) {
      final name = numberedName('cull_session.damaged.json', number);
      final path = p.join(file.parent.path, name);
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.notFound) continue;
      await copyFile(file, path);
      return name;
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

  Future<bool> _write(Directory folder) async {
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
      await unfinished.rename(p.join(folder.path, cullSessionFileName));
      return true;
    } on FileSystemException {
      try {
        await unfinished.delete();
      } on FileSystemException {
        // Never created, or on a drive that is gone.
      }
      return false;
    }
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
        final path = p.join(folder.path, cullSessionFileName);
        final type = await FileSystemEntity.type(path);
        if (type == FileSystemEntityType.notFound) return null;
        final newIds = await findNewIds();
        if (newIds.isEmpty) return null;

        final session = await _read(folder);
        final before = Map.of(session._flags);
        if ([...newIds.keys, ...newIds.values].any(before.containsKey)) {
          newIds.keys.forEach(session._flags.remove);
          newIds.forEach((id, newId) {
            session.setFlag(newId, before[id] ?? CullFlag.undecided);
          });
          if (!await session._write(folder)) {
            return 'The decisions on photos that share a name can’t be saved';
          }
        }
        return session.loadIssue;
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
class SessionWriter {
  SessionWriter(this.folder);

  final Directory folder;

  CullSession? _newest;
  Future<bool>? _waiting;

  /// Saves [flags]. Completes with true once this snapshot, or a newer one,
  /// is safely on disk, and with false if that failed.
  Future<bool> write(Map<String, CullFlag> flags) {
    _newest = CullSession(flags);
    return _waiting ??= _inTurn(folder, () {
      _waiting = null;
      return _newest!._write(folder);
    });
  }
}

/// The last thing asked for with the decisions of each folder.
final _lastTurns = <String, Future<void>>{};

/// Does [work] when everything asked for earlier with the decisions in
/// [folder] is done.
///
/// A folder can be opened again while its last decisions are still on their
/// way to a slow card.
Future<T> _inTurn<T>(Directory folder, Future<T> Function() work) {
  final key = p.canonicalize(folder.path);
  final result = Completer<T>();
  // In the root zone, because a turn must not depend on the zone of the one
  // before it. The clock of a widget test, for example, can stand still.
  Zone.root.run(() {
    _lastTurns[key] = (_lastTurns[key] ?? Future<void>.value())
        .then((_) => work())
        .then(result.complete, onError: result.completeError);
  });
  return result.future;
}
