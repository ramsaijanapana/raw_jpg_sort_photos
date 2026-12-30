import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/file_transfer.dart';

import 'file_helpers.dart';

/// Fails the way a drive does, at the moment of copying.
class _FailingFile implements File {
  _FailingFile(this._file, this._copy);

  final File _file;
  final Future<File> Function(String target) _copy;

  @override
  String get path => _file.path;
  @override
  Future<FileStat> stat() => _file.stat();
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<int> length() => _file.length();
  @override
  Future<DateTime> lastModified() => _file.lastModified();
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _file.open(mode: mode);
  @override
  Future<File> copy(String newPath) => _copy(newPath);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A photo that somebody moves [_elsewhere] as soon as the app has seen it.
class _MovedAway implements File {
  _MovedAway(this._file, this._elsewhere);

  final File _file;
  final String _elsewhere;

  @override
  String get path => _file.path;
  @override
  Future<FileStat> stat() => _file.stat();
  @override
  Future<bool> exists() async {
    final isThere = await _file.exists();
    if (isThere) await _file.rename(_elsewhere);
    return isThere;
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _file.open(mode: mode);
  @override
  Stream<List<int>> openRead([int? start, int? end]) =>
      _file.openRead(start, end);
  @override
  Future<File> copy(String newPath) => _file.copy(newPath);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A file on a network drive that deletes it, but whose answer gets lost.
class _DeletedUnheard implements File {
  _DeletedUnheard(this._file);

  final File _file;

  @override
  String get path => _file.path;
  @override
  Future<FileStat> stat() => _file.stat();
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<int> length() => _file.length();
  @override
  Future<DateTime> lastModified() => _file.lastModified();
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _file.open(mode: mode);
  @override
  Future<File> copy(String newPath) => _file.copy(newPath);
  @override
  Future<File> rename(String newPath) => _file.rename(newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    await _file.delete();
    throw PathAccessException(path, const OSError('', 1));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Notes what happens to files, in order.
base class _Recorder extends IOOverrides {
  final events = <String>[];

  @override
  File createFile(String path) => _RecordedFile(super.createFile(path), events);
}

class _RecordedFile implements File {
  _RecordedFile(this._file, this._events);

  final File _file;
  final List<String> _events;

  @override
  String get path => _file.path;
  @override
  Future<FileStat> stat() => _file.stat();
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<int> length() => _file.length();
  @override
  Future<DateTime> lastModified() => _file.lastModified();
  @override
  Future<void> setLastModified(DateTime time) => _file.setLastModified(time);
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      _RecordedHandle(await _file.open(mode: mode), _events);
  @override
  Future<File> copy(String newPath) {
    _events.add('copy');
    return _file.copy(newPath);
  }

  @override
  Future<File> rename(String newPath) {
    _events.add('name');
    return _file.rename(newPath);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) {
    _events.add('delete');
    return _file.delete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Another program that saves something into [photo] as soon as its copy is at
/// [target].
base class _LateEdit extends IOOverrides {
  _LateEdit(this.photo, this.target);

  final String photo;
  final String target;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    if (path == target && file.existsSync()) {
      super.createFile(photo).writeAsStringSync('new');
    }
    return file;
  }
}

/// A drive that answers every flush with an error.
base class _BadDrive extends IOOverrides {
  _BadDrive(this.errorCode);

  final int errorCode;

  @override
  File createFile(String path) =>
      _BadFile(super.createFile(path), OSError('', errorCode));
}

class _BadFile implements File {
  _BadFile(this._file, this._error);

  final File _file;
  final OSError _error;

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      _BadHandle(await _file.open(mode: mode), _error);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BadHandle implements RandomAccessFile {
  _BadHandle(this._handle, this._error);

  final RandomAccessFile _handle;
  final OSError _error;

  @override
  Future<int> length() => _handle.length();
  @override
  Future<RandomAccessFile> flush() =>
      Future.error(FileSystemException('flush failed', '', _error));
  @override
  Future<void> close() => _handle.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordedHandle implements RandomAccessFile {
  _RecordedHandle(this._handle, this._events);

  final RandomAccessFile _handle;
  final List<String> _events;

  @override
  Future<int> length() => _handle.length();
  @override
  Future<RandomAccessFile> flush() {
    _events.add('flush');
    return _handle.flush();
  }

  @override
  Future<void> close() => _handle.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory from;
  late Directory to;

  setUp(() {
    from = tempFolder();
    to = tempFolder();
  });

  String target(String name) => p.join(to.path, name);

  group('copyFile', () {
    test('copies content and date and leaves nothing else behind', () async {
      final taken = DateTime(2019, 5, 4, 12);
      final photo = put(from, 'IMG_1.ARW', 'raw')..setLastModifiedSync(taken);

      await copyFile(photo, target('IMG_1.ARW'));

      expect(treeOf(to), {'IMG_1.ARW': 'raw'});
      expect(File(target('IMG_1.ARW')).lastModifiedSync(), taken);
      expect(treeOf(from), {'IMG_1.ARW': 'raw'});
    });

    test('never shows a partial copy under the photo’s name', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      var seen = <String>[];
      final slow = _FailingFile(photo, (path) async {
        File(path).writeAsStringSync('r');
        seen = treeOf(to).keys.toList();
        File(path).writeAsStringSync('raw');
        return File(path);
      });

      await copyFile(slow, target('IMG_1.ARW'));

      expect(seen.single, startsWith('.'));
      expect(p.extension(seen.single), isNot('.ARW'));
      expect(treeOf(to), {'IMG_1.ARW': 'raw'});
    });

    test('a copy that came out short is thrown away', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      final broken = _FailingFile(
        photo,
        (path) => File(path).writeAsString('r'),
      );

      await expectLater(
        copyFile(broken, target('IMG_1.ARW')),
        throwsA(isA<FileSystemException>()),
      );
      expect(treeOf(to), isEmpty);
    });

    test('a photo that is changed while it is copied is not copied', () async {
      // Some programs write a rating into a photo, which keeps its size. What
      // the copy got could be the old photo with the new date.
      for (final change in ['new', 'longer']) {
        final photo = put(from, 'IMG_1.ARW', 'raw')
          ..setLastModifiedSync(DateTime(2019, 5, 4, 12));
        final changing = _FailingFile(photo, (path) async {
          final copy = await photo.copy(path);
          photo.writeAsStringSync(change);
          return copy;
        });

        await expectLater(
          copyFile(changing, target('IMG_1.ARW')),
          throwsA(
            isA<FileSystemException>().having(
              (e) => e.message,
              'message',
              'The photo was changed while it was copied',
            ),
          ),
        );
        expect(treeOf(to), isEmpty);
        expect(treeOf(from), {'IMG_1.ARW': change});
      }
    });

    test('a copy that fails halfway is thrown away', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      final broken = _FailingFile(photo, (path) {
        File(path).writeAsStringSync('r');
        throw FileSystemException('Cannot copy', path);
      });

      await expectLater(
        copyFile(broken, target('IMG_1.ARW')),
        throwsA(isA<FileSystemException>()),
      );
      expect(treeOf(to), isEmpty);
    });

    test('a copy is on the disk before it gets its name', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');

      final recorder = _Recorder();
      await IOOverrides.runWithIOOverrides(
        () => copyFile(File(photo.path), target('IMG_1.ARW')),
        recorder,
      );

      expect(recorder.events, ['copy', 'flush', 'name']);
    });

    test('a copy that is damaged before it is on the disk is thrown away',
        () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      final copy = await UnnamedCopy.of(photo, target('IMG_1.ARW'));
      (to.listSync().single as File).writeAsStringSync('');

      await expectLater(copy.flush(), throwsA(isA<FileSystemException>()));
      expect(treeOf(to), isEmpty);
    });

    test('a locked photo can be copied like any other', () async {
      final taken = DateTime(2019, 5, 4, 12);
      final photo = put(from, 'IMG_1.ARW', 'raw')..setLastModifiedSync(taken);
      if (!lockOrSkip(photo)) return;

      await copyFile(photo, target('IMG_1.ARW'));

      expect(treeOf(to), {'IMG_1.ARW': 'raw'});
      expect(File(target('IMG_1.ARW')).lastModifiedSync(), taken);
    });

    test('a photo that is shown through a link becomes a file', () async {
      final taken = DateTime(2019, 5, 4, 12);
      put(from, 'elsewhere/IMG_1.ARW', 'raw').setLastModifiedSync(taken);
      final link =
          linkOrSkip(p.join(from.path, 'IMG_1.ARW'), 'elsewhere/IMG_1.ARW');
      if (link == null) return;

      await copyFile(File(link.path), target('IMG_1.ARW'));

      expect(treeOf(to), {'IMG_1.ARW': 'raw'});
      expect(File(target('IMG_1.ARW')).lastModifiedSync(), taken);
    });

    test('a photo that is moved away just then leaves no empty one behind',
        () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      final elsewhere = tempFolder();
      final leaving = _MovedAway(photo, p.join(elsewhere.path, 'IMG_1.ARW'));

      try {
        await copyFile(leaving, target('IMG_1.ARW'));
      } on FileSystemException {
        // On a Mac, which looks whether it is locked. Others may copy it.
      }
      for (final folder in [from, to, elsewhere]) {
        expect(treeOf(folder).values, everyElement('raw'));
      }
    });

    test('a name that was taken meanwhile is left alone', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      final late = _FailingFile(photo, (path) {
        put(to, 'IMG_1.ARW', 'someone was faster');
        return photo.copy(path);
      });

      await expectLater(
        copyFile(late, target('IMG_1.ARW')),
        throwsA(isA<FileSystemException>()),
      );
      expect(treeOf(to), {'IMG_1.ARW': 'someone was faster'});
    });
  });

  group('a copy that somebody has open for a moment', () {
    late UnnamedCopy copy;
    late Future<void> isClosed;

    setUp(() async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      copy = await UnnamedCopy.of(photo, target('IMG_1.ARW'));
      isClosed = holdOpen(to.listSync().single as File);
    });

    test('gets its name', () async {
      await copy.giveName();

      await isClosed;
      expect(treeOf(to), {'IMG_1.ARW': 'raw'});
    });

    test('is thrown away', () async {
      await copy.discard();

      await isClosed;
      expect(treeOf(to), isEmpty);
    });
  });

  group('moveFile', () {
    test('renames within a drive', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');

      await moveFile(photo, target('IMG_1.ARW'));

      expect(treeOf(from), isEmpty);
      expect(treeOf(to), {'IMG_1.ARW': 'raw'});
    });

    test('waits while somebody has the photo open for a moment', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      final isClosed = holdOpen(photo);

      await moveFile(photo, target('IMG_1.ARW'));

      await isClosed;
      expect(treeOf(from), isEmpty);
      expect(treeOf(to), {'IMG_1.ARW': 'raw'});
    });

    test('never replaces a file that has the name', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      for (final (name, content) in [
        ('IMG_1.ARW', 'someone was faster'),
        // Not even one of the same content: it is not ours to replace.
        ('IMG_2.ARW', 'raw'),
      ]) {
        put(to, name, content);

        await expectLater(
          moveFile(photo, target(name)),
          throwsA(
            isA<FileSystemException>()
                .having((e) => e.message, 'message', contains('name')),
          ),
        );
      }
      expect(treeOf(from), {'IMG_1.ARW': 'raw'});
      expect(
        treeOf(to),
        {'IMG_1.ARW': 'someone was faster', 'IMG_2.ARW': 'raw'},
      );
    });

    test('nor a link, even one that leads nowhere', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      if (linkOrSkip(target('IMG_1.ARW'), 'gone') == null) return;

      await expectLater(
        moveFile(photo, target('IMG_1.ARW')),
        throwsA(isA<FileSystemException>()),
      );
      expect(treeOf(from), {'IMG_1.ARW': 'raw'});
      expect(treeOf(to), {'IMG_1.ARW': '-> gone'});
    });

    test('copies to another drive, then removes the original', () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final taken = DateTime(2019, 5, 4, 12);
      final photo = put(from, 'IMG_1.ARW', 'raw')..setLastModifiedSync(taken);

      await moveFile(photo, p.join(other.path, 'IMG_1.ARW'));

      expect(treeOf(from), isEmpty);
      expect(treeOf(other), {'IMG_1.ARW': 'raw'});
      expect(
        File(p.join(other.path, 'IMG_1.ARW')).lastModifiedSync(),
        taken,
      );
    });

    test('waits to remove an original that somebody has open for a moment',
        () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final photo = put(from, 'IMG_1.ARW', 'raw');
      final isClosed = holdOpen(photo);

      await moveFile(photo, p.join(other.path, 'IMG_1.ARW'));

      await isClosed;
      expect(treeOf(from), isEmpty);
      expect(treeOf(other), {'IMG_1.ARW': 'raw'});
    });

    test('the original goes only when the copy is safe on the other drive',
        () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final photo = put(from, 'IMG_1.ARW', 'raw');

      final recorder = _Recorder();
      await IOOverrides.runWithIOOverrides(
        () => moveFile(File(photo.path), p.join(other.path, 'IMG_1.ARW')),
        recorder,
      );

      expect(
        recorder.events,
        ['name', 'copy', 'flush', 'name', 'flush', 'delete'],
        reason: 'the first is the attempt to rename across drives',
      );
    });

    test('keeps an original that somebody has changed in the meantime',
        () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final photo = put(from, 'IMG_1.ARW', 'raw')
        ..setLastModifiedSync(DateTime(2019, 5, 4, 12));
      final target = p.join(other.path, 'IMG_1.ARW');

      await expectLater(
        IOOverrides.runWithIOOverrides(
          () => moveFile(File(photo.path), target),
          _LateEdit(photo.path, target),
        ),
        throwsA(
          isA<FileSystemException>()
              .having((e) => e.message, 'message', contains('has changed')),
        ),
      );
      expect(treeOf(from), {'IMG_1.ARW': 'new'});
      expect(treeOf(other), {'IMG_1.ARW': 'raw'});
    });

    test('keeps the original when it cannot be removed after copying',
        () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final photo = put(from, 'IMG_1.ARW', 'raw');
      if (!makeReadOnly(from)) {
        return markTestSkipped('Folders can’t be made read-only here');
      }

      await expectLater(
        moveFile(photo, p.join(other.path, 'IMG_1.ARW')),
        throwsA(
          isA<FileSystemException>()
              .having((e) => e.message, 'message', contains('copied')),
        ),
      );
      expect(treeOf(from), {'IMG_1.ARW': 'raw'});
      expect(treeOf(other), {'IMG_1.ARW': 'raw'});
    });

    test('an original that is gone after all does not come back empty',
        () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final photo = put(from, 'IMG_1.ARW', 'raw');

      await expectLater(
        moveFile(_DeletedUnheard(photo), p.join(other.path, 'IMG_1.ARW')),
        throwsA(isA<FileSystemException>()),
      );
      expect(treeOf(from), isEmpty);
      expect(treeOf(other), {'IMG_1.ARW': 'raw'});
    });

    test('does not copy when a rename fails for another reason', () async {
      final photo = put(from, 'IMG_1.ARW', 'raw');

      await expectLater(
        moveFile(photo, target('missing/IMG_1.ARW')),
        throwsA(isA<FileSystemException>()),
      );
      expect(treeOf(from), {'IMG_1.ARW': 'raw'});
      expect(treeOf(to), isEmpty);
    });
  });

  group('flushToDisk', () {
    Future<void> flushFailingWith(int errorCode) {
      final photo = put(from, 'IMG_1.ARW', 'raw');
      return IOOverrides.runWithIOOverrides(
        () => flushToDisk(photo.path, 3),
        _BadDrive(errorCode),
      );
    }

    test('a drive that cannot flush is no reason to fail', () async {
      final notSupported = Platform.isWindows
          ? const [1, 50]
          : Platform.isMacOS
              ? const [22, 45, 78, 102]
              : const [22, 38, 95];
      for (final errorCode in notSupported) {
        await flushFailingWith(errorCode);
      }
    });

    test('a drive that failed to write is', () async {
      await expectLater(
        flushFailingWith(5),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('a file that is no longer whole is, too', () async {
      final photo = put(from, 'IMG_1.ARW', 'ra');

      await expectLater(
        flushToDisk(photo.path, 3),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('sameContent', () {
    late File ours;
    late File theirs;

    setUp(() {
      ours = File(p.join(from.path, 'a'));
      theirs = File(p.join(to.path, 'b'));
    });

    test('a file is the same as itself and as its copy', () async {
      ours.writeAsBytesSync(Uint8List(5 * 1024 * 1024));
      ours.copySync(theirs.path);

      expect(await sameContent(ours, ours.path), isTrue);
      expect(await sameContent(ours, theirs.path), isTrue);
    });

    test('empty files are the same', () async {
      ours.createSync();
      theirs.createSync();

      expect(await sameContent(ours, theirs.path), isTrue);
    });

    test('one byte is enough to tell two files apart', () async {
      const mega = 1024 * 1024;
      final random = Random(1);
      for (final size in [1, 7, 8, 9, 400000, mega, mega + 1, 3 * mega + 13]) {
        final bytes = Uint8List.fromList(
          List.generate(size, (_) => random.nextInt(256)),
        );
        ours.writeAsBytesSync(bytes);
        theirs.writeAsBytesSync(bytes);
        expect(await sameContent(ours, theirs.path), isTrue, reason: '$size');
        for (final at in {
          0,
          size - 1,
          for (var i = 0; i < 4; i++) random.nextInt(size),
        }) {
          bytes[at] ^= 1;
          theirs.writeAsBytesSync(bytes);
          bytes[at] ^= 1;
          expect(
            await sameContent(ours, theirs.path),
            isFalse,
            reason: 'byte $at of $size',
          );
        }
      }
    });

    test('a copy with a hole in it is not the same, whatever its date',
        () async {
      final date = DateTime(2024, 5, 1, 12);
      final bytes = Uint8List(24 * 1024 * 1024)..fillRange(0, 12 << 20, 1);
      ours
        ..writeAsBytesSync(bytes)
        ..setLastModifiedSync(date);
      theirs
        ..writeAsBytesSync(bytes..fillRange(100 << 10, 3300 << 10, 0))
        ..setLastModifiedSync(date);

      expect(await sameContent(ours, theirs.path), isFalse);
    });

    test('nor is one that breaks off', () async {
      ours.writeAsBytesSync(Uint8List(2 << 20));
      theirs.writeAsBytesSync(Uint8List(1 << 20));

      expect(await sameContent(ours, theirs.path), isFalse);
    });

    test('something unreadable at the destination is not the same', () async {
      ours.writeAsStringSync('raw');

      expect(await sameContent(ours, to.path), isFalse);
      expect(await sameContent(ours, target('missing')), isFalse);
    });

    test('a link to a photo is no copy of it', () async {
      ours.writeAsStringSync('raw');
      final link = linkOrSkip(target('link'), ours.path);
      if (link == null) return;

      expect(await sameContent(ours, link.path), isFalse);
      // But it is itself, for a photo that is shown through a link.
      expect(await sameContent(File(link.path), link.path), isTrue);
    });

    test('an original that cannot be read is an error', () async {
      theirs.writeAsStringSync('raw');

      await expectLater(
        sameContent(File(from.path), theirs.path),
        throwsA(isA<FileSystemException>()),
      );
    });
  });
}
