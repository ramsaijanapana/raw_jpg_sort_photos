import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/exporter.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/scanner.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

/// The power fails, or the app is killed, at every moment there is.
void main() {
  late Directory shoot;
  late Directory other;

  const photos = {
    'IMG_1.ARW': 'raw one',
    'IMG_1.JPG': 'jpg one',
    'IMG_1.xmp': 'edits one',
    'IMG_2.ARW': 'raw two',
    'IMG_3.JPG': 'jpg three',
  };
  const taken = 'another photo that has the name of the second one';
  const decisions = {'IMG_1': CullFlag.keep, 'IMG_3': CullFlag.skip};

  /// What a person sees: unfinished files are hidden. Also looks into a `RAW/`
  /// that leads to another drive.
  Map<String, String> visible(Directory folder) => {
        for (final MapEntry(:key, :value) in treeOf(folder).entries)
          if (value.startsWith('-> '))
            for (final MapEntry(key: name, :value)
                in treeOf(Directory(p.join(folder.path, key))).entries)
              '$key/$name': value
          else
            key: value,
      }..removeWhere((name, _) => p.basename(name).startsWith('.'));

  // The power only goes out for folders that are made after it was set up.
  Future<SortResult> sort(Directory output) => sortPhotos(
        input: Directory(shoot.path),
        output: Directory(output.path),
        includeSidecars: true,
        onConflict: ConflictPolicy.keepBoth,
      );

  /// Interrupts [work] at one change to the disk after the other, each time
  /// with new folders, and calls [check] after each.
  Future<void> interrupt(
    Future<void> Function() work, {
    Future<void> Function()? prepare,
    required Future<void> Function() check,
  }) async {
    for (var changes = 0;; changes++) {
      shoot = tempFolder();
      other = tempFolder();
      photos.forEach((name, content) => put(shoot, name, content));
      put(shoot, 'RAW/IMG_2.ARW', taken);
      await CullSession(decisions).save(shoot);
      await prepare?.call();

      final power = _Power(changes);
      IOOverrides.global = power;
      final done = Completer<void>();
      // Whatever still runs in the background is cut off, too.
      runZonedGuarded(
        () => work().whenComplete(done.complete),
        (error, _) => expect(error, isA<_PowerCut>()),
      );
      await done.future;
      IOOverrides.global = null;
      if (!power.isOut) {
        expect(changes, greaterThan(3), reason: 'it was interrupted at all');
        return;
      }

      printOnFailure('The power failed at change ${changes + 1}');
      for (final folder in [shoot, other]) {
        visible(folder).forEach((name, content) {
          if (name == cullSessionFileName) {
            expect(() => jsonDecode(content), returnsNormally);
          } else {
            expect([...photos.values, taken], contains(content), reason: name);
          }
        });
      }
      expect(
        visible(shoot).values,
        containsAll([...photos.values, taken]),
        reason: 'all photos are still there',
      );
      await check();
      final session = await CullSession.load(shoot);
      expect(session.loadIssue, isNull);
      final flags = {
        for (final photo in await scanPhotos(shoot))
          photo.id: session.flagFor(photo.id),
      };
      expect(
        flags,
        allOf([
          for (final MapEntry(:key, :value) in decisions.entries)
            containsPair(key, value),
        ]),
      );
    }
  }

  tearDown(() => IOOverrides.global = null);

  const inPlace = {
    'RAW/IMG_1.ARW': 'raw one',
    'RAW/IMG_1.xmp': 'edits one',
    'RAW/IMG_2.ARW': taken,
    'RAW/IMG_2 (1).ARW': 'raw two',
    'JPG/IMG_1.JPG': 'jpg one',
    'JPG/IMG_3.JPG': 'jpg three',
  };

  Future<void> sortTheRest() async {
    final result = await sort(shoot);

    expect(result.failures, isEmpty);
    expect(visible(shoot)..remove(cullSessionFileName), inPlace);
  }

  test('of a sort in place', () async {
    await interrupt(() => sort(shoot), check: sortTheRest);
  });

  test('of a sort into a RAW/ on another drive', () async {
    if (folderOnOtherDrive() == null) {
      return markTestSkipped('Needs a second drive');
    }
    await interrupt(
      () => sort(shoot),
      prepare: () async {
        final drive = folderOnOtherDrive()!;
        put(drive, 'IMG_2.ARW', taken);
        Directory(p.join(shoot.path, 'RAW')).deleteSync(recursive: true);
        Link(p.join(shoot.path, 'RAW')).createSync(drive.path);
      },
      check: () async => expect((await sort(shoot)).failures, isEmpty),
    );
  });

  test('of an undo', () async {
    late SortResult sorted;
    await interrupt(
      () => undoSort(sorted),
      prepare: () async => sorted = await sort(shoot),
      check: sortTheRest,
    );
  });

  test('of a copy', () async {
    await interrupt(
      () => sort(other),
      check: () async {
        final result = await sort(other);

        expect(result.failures, isEmpty);
        expect(visible(other)..remove(cullSessionFileName), {
          'RAW/IMG_1.ARW': 'raw one',
          'RAW/IMG_1.xmp': 'edits one',
          'RAW/IMG_2.ARW': 'raw two',
          'JPG/IMG_1.JPG': 'jpg one',
          'JPG/IMG_3.JPG': 'jpg three',
        });
        expect((await CullSession.load(other)).flags, decisions);
      },
    );
  });

  test('of an export', () async {
    Future<ExportResult> export() async {
      final pairs = await scanPhotos(Directory(shoot.path));
      return exportKept(
        source: Directory(shoot.path),
        destination: Directory(other.path),
        pairs: pairs,
        session: CullSession({
          for (final photo in pairs) photo.id: CullFlag.keep,
        }),
        includeJpgs: true,
        includeSidecars: true,
      );
    }

    await interrupt(
      export,
      check: () async {
        final result = await export();

        expect(result.failures, isEmpty);
        expect(visible(other), {
          ...photos,
          'IMG_2.ARW': taken,
          'IMG_2 (1).ARW': 'raw two',
        });
      },
    );
  });

  test('of saving decisions', () async {
    await interrupt(
      () async {
        final writer = SessionWriter(Directory(shoot.path));
        await writer.load();
        await writer.write({...decisions, 'IMG_2': CullFlag.keep});
        await writer.write({...decisions, 'IMG_2': CullFlag.skip});
      },
      check: () async {},
    );
  });
}

/// What everything ends with that is done with files once the power is out.
class _PowerCut implements Exception {}

/// Lets the power fail after some changes to the disk. The next one is still
/// begun, and nothing at all happens after that.
base class _Power extends IOOverrides {
  _Power(this._changesLeft);

  int _changesLeft;
  bool get isOut => _changesLeft < 0;

  void check() {
    if (isOut) throw _PowerCut();
  }

  /// Does [work], or only what [begun] does when the power fails.
  Future<T> change<T>(
    Future<T> Function() work, [
    Future<void> Function()? begun,
  ]) async {
    check();
    _changesLeft--;
    if (!isOut) return work();
    await begun?.call();
    throw _PowerCut();
  }

  FileSystemEntity watch(FileSystemEntity entity) => switch (entity) {
        final File file => _File(file, this),
        final Directory directory => _Directory(directory, this),
        _ => entity,
      };

  @override
  File createFile(String path) => _File(super.createFile(path), this);

  @override
  Directory createDirectory(String path) =>
      _Directory(super.createDirectory(path), this);

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) {
    check();
    return super.fseGetType(path, followLinks);
  }
}

class _File implements File {
  _File(this._file, this._power);

  final File _file;
  final _Power _power;

  Future<T> _read<T>(Future<T> Function() work) {
    _power.check();
    return work();
  }

  @override
  String get path => _file.path;
  @override
  Directory get parent => _Directory(_file.parent, _power);

  @override
  Future<FileStat> stat() => _read(_file.stat);
  @override
  Future<bool> exists() => _read(_file.exists);
  @override
  Future<int> length() => _read(_file.length);
  @override
  Future<DateTime> lastModified() => _read(_file.lastModified);
  @override
  Future<Uint8List> readAsBytes() => _read(_file.readAsBytes);
  @override
  Future<String> resolveSymbolicLinks() => _read(_file.resolveSymbolicLinks);
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _read(() => _file.open(mode: mode));

  @override
  Future<File> copy(String newPath) => _power.change(
        () => _file.copy(newPath),
        () => _writeHalf(File(newPath), _file.readAsStringSync()),
      );
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) =>
      _power.change(
        () => _file.writeAsString(contents),
        () => _writeHalf(_file, contents),
      );
  @override
  Future<File> rename(String newPath) =>
      _power.change(() => _file.rename(newPath));
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _power.change(_file.delete);
  @override
  Future<void> setLastModified(DateTime time) =>
      _power.change(() => _file.setLastModified(time));

  static Future<void> _writeHalf(File file, String content) async =>
      file.writeAsStringSync(content.substring(0, content.length ~/ 2));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Directory implements Directory {
  _Directory(this._directory, this._power);

  final Directory _directory;
  final _Power _power;

  @override
  String get path => _directory.path;
  @override
  Directory get parent => _Directory(_directory.parent, _power);

  @override
  Future<bool> exists() async {
    _power.check();
    return _directory.exists();
  }

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) {
    _power.check();
    return _directory
        .list(recursive: recursive, followLinks: followLinks)
        .map(_power.watch);
  }

  @override
  String resolveSymbolicLinksSync() => _directory.resolveSymbolicLinksSync();
  @override
  Future<Directory> create({bool recursive = false}) =>
      _power.change(() => _directory.create(recursive: recursive));
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _power.change(() => _directory.delete(recursive: recursive));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
