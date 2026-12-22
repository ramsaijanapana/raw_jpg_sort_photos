import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/models.dart';

import 'file_helpers.dart';

/// Does something each time an unfinished file is about to be flushed.
base class _BeforeFlush extends IOOverrides {
  _BeforeFlush(this._action);

  final void Function() _action;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path.endsWith('.tmp') ? _UnfinishedFile(file, _action) : file;
  }
}

class _UnfinishedFile implements File {
  _UnfinishedFile(this._file, this._beforeFlush);

  final File _file;
  final void Function() _beforeFlush;

  @override
  String get path => _file.path;
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) =>
      _file.writeAsString(contents);
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) {
    _beforeFlush();
    return _file.open(mode: mode);
  }

  @override
  Future<File> rename(String newPath) => _file.rename(newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _file.delete();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cull_test_');
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  group('CullSession.load', () {
    test('returns empty session when file does not exist', () async {
      final session = await CullSession.load(tmp);
      expect(session.flags, isEmpty);
    });

    test('loads keep and skip flags from valid JSON', () async {
      final file = File(p.join(tmp.path, 'cull_session.json'));
      await file.writeAsString('{"IMG_001":"keep","IMG_002":"skip"}');

      final session = await CullSession.load(tmp);
      expect(session.flagFor('IMG_001'), CullFlag.keep);
      expect(session.flagFor('IMG_002'), CullFlag.skip);
    });

    test('missing stem returns undecided', () async {
      final file = File(p.join(tmp.path, 'cull_session.json'));
      await file.writeAsString('{"IMG_001":"keep"}');

      final session = await CullSession.load(tmp);
      expect(session.flagFor('IMG_999'), CullFlag.undecided);
    });

    test('corrupt JSON returns empty session without throwing', () async {
      final file = File(p.join(tmp.path, 'cull_session.json'));
      await file.writeAsString('{ this is not valid json }');

      final session = await CullSession.load(tmp);
      expect(session.flags, isEmpty);
    });

    test('empty JSON object returns empty session', () async {
      final file = File(p.join(tmp.path, 'cull_session.json'));
      await file.writeAsString('{}');

      final session = await CullSession.load(tmp);
      expect(session.flags, isEmpty);
    });

    test('unknown flag values are ignored (treated as undecided)', () async {
      final file = File(p.join(tmp.path, 'cull_session.json'));
      await file.writeAsString('{"IMG_001":"maybe","IMG_002":"keep"}');

      final session = await CullSession.load(tmp);
      expect(session.flagFor('IMG_001'), CullFlag.undecided);
      expect(session.flagFor('IMG_002'), CullFlag.keep);
    });

    test('JSON array (wrong type) returns empty session', () async {
      final file = File(p.join(tmp.path, 'cull_session.json'));
      await file.writeAsString('["keep", "skip"]');

      final session = await CullSession.load(tmp);
      expect(session.flags, isEmpty);
    });
  });

  group('CullSession.save', () {
    test('saves keep and skip flags, omits undecided', () async {
      final session = CullSession({
        'IMG_001': CullFlag.keep,
        'IMG_002': CullFlag.skip,
        'IMG_003': CullFlag.undecided,
      });

      await session.save(tmp);

      final file = File(p.join(tmp.path, 'cull_session.json'));
      expect(file.existsSync(), isTrue);

      final decoded = jsonDecode(await file.readAsString()) as Map;
      expect(decoded.containsKey('IMG_001'), isTrue);
      expect(decoded['IMG_001'], 'keep');
      expect(decoded.containsKey('IMG_002'), isTrue);
      expect(decoded['IMG_002'], 'skip');
      // Undecided should NOT be present
      expect(decoded.containsKey('IMG_003'), isFalse);
    });

    test('saves empty object when all flags undecided', () async {
      final session = CullSession({
        'A': CullFlag.undecided,
      });

      await session.save(tmp);

      final file = File(p.join(tmp.path, 'cull_session.json'));
      final decoded = jsonDecode(await file.readAsString()) as Map;
      expect(decoded, isEmpty);
    });

    test('save failure is silent (no throw)', () async {
      // Use a directory that doesn't exist -> save should not throw
      final nonExist = Directory(p.join(tmp.path, 'non_existent_dir'));
      final session = CullSession({'A': CullFlag.keep});

      // Should complete without throwing
      await expectLater(session.save(nonExist), completes);
    });
  });

  group('Round-trip', () {
    test('save then load produces identical flags', () async {
      final original = CullSession({
        'photo1': CullFlag.keep,
        'photo2': CullFlag.skip,
        'photo3': CullFlag.keep,
      });

      await original.save(tmp);
      final loaded = await CullSession.load(tmp);

      expect(loaded.flagFor('photo1'), CullFlag.keep);
      expect(loaded.flagFor('photo2'), CullFlag.skip);
      expect(loaded.flagFor('photo3'), CullFlag.keep);
    });

    test('format matches Python format: {"stem": "keep"|"skip"}', () async {
      final session = CullSession({
        'DSC_0001': CullFlag.keep,
        'DSC_0002': CullFlag.skip,
      });
      await session.save(tmp);

      final file = File(p.join(tmp.path, 'cull_session.json'));
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;

      // Exact format check matching Python {"stem": "keep"|"skip"}
      expect(decoded['DSC_0001'], 'keep');
      expect(decoded['DSC_0002'], 'skip');
      expect(decoded.length, 2); // No extra fields
    });
  });

  group('setFlag / flagFor', () {
    test('setFlag updates flag correctly', () {
      final session = CullSession();
      session.setFlag('photo1', CullFlag.keep);
      expect(session.flagFor('photo1'), CullFlag.keep);

      session.setFlag('photo1', CullFlag.skip);
      expect(session.flagFor('photo1'), CullFlag.skip);
    });

    test('setFlag undecided removes the entry', () {
      final session = CullSession({'photo1': CullFlag.keep});
      session.setFlag('photo1', CullFlag.undecided);
      expect(session.flags.containsKey('photo1'), isFalse);
      expect(session.flagFor('photo1'), CullFlag.undecided);
    });
  });

  group('a damaged file', () {
    const original = '{"IMG_1":"keep","IMG_2":"skip","IMG_3":"ke';

    test('gives up every decision that is complete, and says so', () async {
      put(tmp, cullSessionFileName, original);

      final session = await CullSession.load(tmp);

      expect(session.flags, {
        'IMG_1': CullFlag.keep,
        'IMG_2': CullFlag.skip,
      });
      expect(session.loadIssue, contains('2 decisions'));
    });

    test('of a large shoot', () async {
      final decisions = [for (var i = 1; i <= 1200; i++) '"IMG_$i":"keep"'];
      put(tmp, cullSessionFileName, '{${decisions.join(',')},"IMG_');

      final session = await CullSession.load(tmp);

      expect(session.loadIssue, contains('1,200 decisions'));
    });

    test('is kept under another name, which the message gives', () async {
      put(tmp, cullSessionFileName, original);

      final session = await CullSession.load(tmp);
      await session.save(tmp);

      final kept = treeOf(tmp)..remove(cullSessionFileName);
      expect(kept.values, [original]);
      expect(session.loadIssue, contains(kept.keys.single));
    });

    test('is reported once, and does not lose what was recovered', () async {
      put(tmp, cullSessionFileName, original);
      await CullSession.load(tmp);

      final again = await CullSession.load(tmp);

      expect(again.loadIssue, isNull);
      expect(again.flags, hasLength(2));
      expect(treeOf(tmp), hasLength(2));
    });

    test('does not replace one that was kept earlier', () async {
      put(tmp, cullSessionFileName, original);
      await CullSession.load(tmp);
      put(tmp, cullSessionFileName, '{"IMG_9":"keep');
      final session = await CullSession.load(tmp);

      expect(session.flags, isEmpty);
      expect(session.loadIssue, isNotNull);
      expect(
        treeOf(tmp).values,
        containsAll([original, '{"IMG_9":"keep']),
      );
    });

    test('with the rest of an older, longer one behind it', () async {
      // What two overlapping writes used to leave behind.
      put(
        tmp,
        cullSessionFileName,
        r'{"IMG_1":"skip","\u00c9":"keep"}G_2":"keep","IMG_1":"keep","IMG_3":"skip"}',
      );

      final session = await CullSession.load(tmp);

      expect(session.flags, {
        'IMG_1': CullFlag.skip,
        'É': CullFlag.keep,
        'IMG_3': CullFlag.skip,
      });
    });

    test('that is not even text, or empty', () async {
      final file = File(p.join(tmp.path, cullSessionFileName))
        ..writeAsBytesSync([0, 0xff, 0xfe, ...'"IMG_1": "keep"'.codeUnits, 0]);
      expect((await CullSession.load(tmp)).flags, {'IMG_1': CullFlag.keep});

      file.writeAsStringSync('');
      final empty = await CullSession.load(tmp);
      expect(empty.flags, isEmpty);
      expect(empty.loadIssue, isNotNull);
    });

    test('cannot be kept in a folder that refuses files, but still loads',
        () async {
      put(tmp, cullSessionFileName, original);
      final before = treeOf(tmp);
      if (!makeReadOnly(tmp)) {
        return markTestSkipped('Folders can’t be made read-only here');
      }

      final session = await CullSession.load(tmp);

      expect(session.flags, hasLength(2));
      expect(session.loadIssue, isNotNull);
      expect(treeOf(tmp), before);
    });
  });

  test('a damaged file that is locked is not copied over and over', () async {
    final file = put(tmp, cullSessionFileName, '{"IMG_1":"keep","IMG_2":"ke');
    if (!lockOrSkip(file)) return;
    final before = treeOf(tmp);

    for (var i = 0; i < 3; i++) {
      final session = await CullSession.load(tmp);

      expect(session.flags, {'IMG_1': CullFlag.keep});
      expect(session.loadIssue, contains('1 decision was recovered'));
      expect(session.loadIssue, isNot(contains('kept')));
    }
    expect(treeOf(tmp), before);
  });

  group('a file that cannot be read', () {
    test('is an error rather than an empty session', () async {
      Directory(p.join(tmp.path, cullSessionFileName)).createSync();

      await expectLater(
        CullSession.load(tmp),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('so is a folder that has gone', () async {
      await expectLater(
        CullSession.load(Directory(p.join(tmp.path, 'gone'))),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('while another window or computer decides in the same folder', () {
    Map<String, dynamic> saved() {
      final file = File(p.join(tmp.path, cullSessionFileName));
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }

    /// What the other one leaves behind: always a whole file.
    void othersSave(Map<String, String> decisions) =>
        put(tmp, cullSessionFileName, jsonEncode(decisions));

    /// The decisions as this window shows them, and what saves them.
    Future<(Map<String, CullFlag>, SessionWriter)> open() async {
      final session = await CullSession.load(tmp);
      return (Map.of(session.flags), SessionWriter(tmp));
    }

    test('both keep what they decided', () async {
      othersSave({'IMG_1': 'keep'});
      final (flags, writer) = await open();

      othersSave({'IMG_1': 'keep', 'IMG_2': 'skip'});
      await writer.write(flags..['IMG_3'] = CullFlag.keep);
      expect(saved(), {'IMG_1': 'keep', 'IMG_2': 'skip', 'IMG_3': 'keep'});

      // Again, now that this window has saved something itself.
      othersSave({...saved().cast(), 'IMG_4': 'skip'});
      await writer.write(flags..['IMG_5'] = CullFlag.keep);
      expect(saved(), {
        'IMG_1': 'keep',
        'IMG_2': 'skip',
        'IMG_3': 'keep',
        'IMG_4': 'skip',
        'IMG_5': 'keep',
      });
    });

    test('a change counts, wherever it was made', () async {
      othersSave({'A': 'keep', 'B': 'keep', 'C': 'keep', 'D': 'keep'});
      final (flags, writer) = await open();

      othersSave({'A': 'skip', 'C': 'keep', 'D': 'skip'});
      flags
        ..remove('C')
        ..['D'] = CullFlag.undecided;
      await writer.write(flags);

      expect(saved(), {'A': 'skip'});
    });

    test('of two decisions on one photo, the last one counts', () async {
      othersSave({'A': 'keep'});
      final (flags, writer) = await open();

      othersSave({'A': 'skip', 'B': 'keep'});
      await writer.write(flags..['B'] = CullFlag.skip);

      expect(saved(), {'A': 'skip', 'B': 'skip'});
    });

    test('a save that failed is made up for', () async {
      othersSave({'A': 'keep'});
      final (flags, writer) = await open();
      final file = File(p.join(tmp.path, cullSessionFileName));
      if (!lockOrSkip(file)) return;
      expect(await writer.write(flags..['B'] = CullFlag.keep), isFalse);
      unlock(file);

      othersSave({'A': 'keep', 'C': 'skip'});
      expect(await writer.write(flags..['D'] = CullFlag.keep), isTrue);

      expect(saved(), {'A': 'keep', 'B': 'keep', 'C': 'skip', 'D': 'keep'});
    });

    test('even at the very same moment', () async {
      othersSave({'A': 'keep'});
      final (flags, writer) = await open();
      var others = 0;
      IOOverrides.global = _BeforeFlush(() {
        if (others < 3) othersSave({...saved().cast(), 'B${others++}': 'skip'});
      });
      addTearDown(() => IOOverrides.global = null);

      expect(await writer.write(flags..['C'] = CullFlag.keep), isTrue);

      expect(
        saved(),
        {'A': 'keep', 'B0': 'skip', 'B1': 'skip', 'B2': 'skip', 'C': 'keep'},
      );
      expect(treeOf(tmp), hasLength(1));
    });

    test('a file that is gone or damaged is written in full', () async {
      final file = File(p.join(tmp.path, cullSessionFileName));
      for (final breakIt in [
        file.deleteSync,
        () => file.writeAsStringSync('{"A":"keep","C":"skip","D":"sk'),
      ]) {
        othersSave({'A': 'keep', 'B': 'skip', 'E': 'keep'});
        final (flags, writer) = await open();

        breakIt();
        await writer.write(flags..remove('E'));

        expect(saved(), containsPair('A', 'keep'));
        expect(saved(), containsPair('B', 'skip'));
        expect(saved(), isNot(contains('E')));
      }
      expect(saved(), containsPair('C', 'skip'));
    });

    test('of a file that is gone, the other one may be first', () async {
      othersSave({'A': 'keep', 'B': 'keep'});
      final (flags, writer) = await open();
      File(p.join(tmp.path, cullSessionFileName)).deleteSync();
      var isBack = false;
      IOOverrides.global = _BeforeFlush(() {
        if (!isBack) othersSave({'A': 'skip', 'B': 'keep'});
        isBack = true;
      });
      addTearDown(() => IOOverrides.global = null);

      await writer.write(flags..['C'] = CullFlag.keep);

      expect(saved(), {'A': 'skip', 'B': 'keep', 'C': 'keep'});
    });

    test('a file that cannot be read is not replaced', () async {
      othersSave({'A': 'keep'});
      final (flags, writer) = await open();
      final file = File(p.join(tmp.path, cullSessionFileName))..deleteSync();
      Directory(file.path).createSync();

      expect(await writer.write(flags..['B'] = CullFlag.skip), isFalse);

      Directory(file.path).deleteSync();
      expect(await writer.write(flags), isTrue);
      expect(saved(), {'A': 'keep', 'B': 'skip'});
    });
  });

  group('shared with the older Python app', () {
    test('reads what json.dumps(indent=2) writes', () async {
      put(
        tmp,
        cullSessionFileName,
        '{\n  "IMG_1": "keep",\n  "\\u00c9t\\u00e9 \\ud83c\\udf05": "skip"\n}',
      );

      final session = await CullSession.load(tmp);

      expect(session.loadIssue, isNull);
      expect(session.flags, {'IMG_1': CullFlag.keep, 'Été 🌅': CullFlag.skip});
    });

    test('writes plain ASCII, which Python reads whatever its encoding',
        () async {
      final names = {'Été 🌅': CullFlag.keep, r'a"b\c': CullFlag.skip};
      await CullSession(names).save(tmp);

      final bytes = File(p.join(tmp.path, cullSessionFileName)).readAsBytesSync();
      expect(bytes.every((byte) => byte < 128), isTrue);
      expect(jsonDecode(ascii.decode(bytes)), {'Été 🌅': 'keep', r'a"b\c': 'skip'});
      expect((await CullSession.load(tmp)).flags, names);
    });
  });

  group('saving', () {
    Map<String, CullFlag> many(int count, [CullFlag flag = CullFlag.keep]) =>
        {for (var i = 0; i < count; i++) 'IMG_$i': flag};

    test('never shows a half-written file', () async {
      await CullSession(many(10)).save(tmp);
      final file = File(p.join(tmp.path, cullSessionFileName));
      var saving = true;
      final saves = () async {
        for (var i = 0; i < 60; i++) {
          await CullSession(many(i.isEven ? 4000 : 10)).save(tmp);
        }
        saving = false;
      }();

      while (saving) {
        final read = jsonDecode(await file.readAsString()) as Map;
        expect(read.length, anyOf(10, 4000));
      }
      await saves;
      expect(treeOf(tmp), hasLength(1));
    });

    test('at the same time leaves one of them, whole', () async {
      for (var round = 0; round < 20; round++) {
        final results = await Future.wait([
          for (var i = 0; i < 12; i++)
            CullSession(many(i.isEven ? 4000 : 10)).save(tmp),
        ]);

        expect(results, everyElement(isTrue));
        final session = await CullSession.load(tmp);
        expect(session.loadIssue, isNull);
        expect(session.flags, hasLength(10), reason: 'the last one asked for');
      }
    });

    test('that fails leaves the saved decisions as they were', () async {
      final disk = smallDisk(64);
      if (disk == null) return markTestSkipped('Needs a disk of its own');
      expect(await CullSession(many(100)).save(disk), isTrue);

      expect(await CullSession(many(20000)).save(disk), isFalse);

      expect(treeOf(disk), hasLength(1));
      final session = await CullSession.load(disk);
      expect(session.loadIssue, isNull);
      expect(session.flags, hasLength(100));
    });
  });

  group('SessionWriter', () {
    Map<String, CullFlag> snapshot(int i) => {'IMG_$i': CullFlag.keep};

    String saved() => (jsonDecode(
          File(p.join(tmp.path, cullSessionFileName)).readAsStringSync(),
        ) as Map)
            .keys
            .single as String;

    test('writes only the newest snapshot once it is free again', () async {
      final writer = SessionWriter(tmp);
      final done = <int, String>{};
      final first = writer.write(snapshot(0));
      await Future<void>.delayed(Duration.zero);

      await Future.wait([
        first.then((_) => done[0] = saved()),
        for (var i = 1; i <= 50; i++)
          writer.write(snapshot(i)).then((ok) {
            expect(ok, isTrue);
            done[i] = saved();
          }),
      ]);

      // None of those that waited was written on its own.
      expect({for (var i = 1; i <= 50; i++) done[i]}, {'IMG_50'});
      expect(saved(), 'IMG_50');
    });

    test('goes on after a write that failed', () async {
      final folder = Directory(p.join(tmp.path, 'later'));
      final writer = SessionWriter(folder);

      expect(await writer.write(snapshot(1)), isFalse);
      folder.createSync();
      expect(await writer.write(snapshot(2)), isTrue);
    });

    test('keeps the snapshot it was given', () async {
      final flags = snapshot(1);
      final writing = SessionWriter(tmp).write(flags);
      flags['IMG_2'] = CullFlag.skip;
      await writing;

      expect((await CullSession.load(tmp)).flags, snapshot(1));
    });

    testWidgets('a save from a widget test does not hold up later ones',
        (tester) async {
      // Not awaited: it cannot finish while the clock of the test stands still.
      unawaited(SessionWriter(tmp).write(snapshot(1)));

      final reopened = await tester.runAsync(() => CullSession.load(tmp));

      expect(reopened?.flags, snapshot(1));
    });

    test('opening the folder again sees every decision made before', () async {
      for (var round = 0; round < 20; round++) {
        final writer = SessionWriter(tmp);
        unawaited(writer.write(snapshot(round)));
        await Future<void>.delayed(Duration.zero);
        unawaited(writer.write(snapshot(round + 100)));

        final reopened = await CullSession.load(tmp);

        expect(reopened.flags, snapshot(round + 100));
        unawaited(writer.write(snapshot(round + 200)));
        await SessionWriter(tmp).write(snapshot(round + 300));
        expect(saved(), 'IMG_${round + 300}');
      }
    });
  });
}
