import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/path_lock.dart';

import 'file_helpers.dart';

/// Gives the tests a temporary folder of their own, so that the lock file is
/// not the one of the other tests that run at the same time.
base class _OwnTemp extends IOOverrides {
  _OwnTemp(this._temp);

  final Directory _temp;

  @override
  Directory getSystemTempDirectory() => _temp;
}

void main() {
  late final Directory temp;
  late Directory folder;

  setUpAll(() async {
    temp = Directory.systemTemp.createTempSync('locks_');
    IOOverrides.global = _OwnTemp(temp);
    // The file is opened once, by the first who needs it.
    (await PathLock.of(['first']))!.release();
    IOOverrides.global = null;
  });

  tearDownAll(() {
    try {
      temp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps the lock file for as long as it is open.
    }
  });

  setUp(() => folder = tempFolder());

  /// Whether [paths] are free.
  Future<bool> areFree(Iterable<String> paths) async {
    final lock = await PathLock.of(paths, shouldCancel: () => true);
    lock?.release();
    return lock != null;
  }

  test('keeps others waiting until it is released', () async {
    final lock = await PathLock.of([folder.path]);
    var isNext = false;
    final next = PathLock.of([folder.path]).then((lock) {
      isNext = true;
      return lock;
    });
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(isNext, isFalse);

    lock!.release();

    (await next)!.release();
    expect(await areFree([folder.path]), isTrue);
  });

  /// Holds the lock on [paths] until the test ends.
  Future<PathLock> hold(Iterable<String> paths) async {
    final lock = (await PathLock.of(paths))!;
    addTearDown(lock.release);
    return lock;
  }

  test('leaves other folders alone', () async {
    await hold([folder.path]);

    expect(await areFree([tempFolder().path]), isTrue);
    expect(await areFree([p.join(folder.path, 'elsewhere')]), isTrue);
  });

  test('one of several paths is enough, and the others stay free', () async {
    final paths = [
      for (final name in ['A', 'B', 'C']) p.join(folder.path, name),
    ];
    await hold([paths[1]]);

    expect(await areFree(paths), isFalse);
    expect(await areFree([paths.first, paths.last]), isTrue);
  });

  test('knows a folder by any name, even before it exists', () async {
    final raws = p.join(folder.path, 'RAW');
    await hold([folder.path, raws]);

    expect(await areFree([p.join(folder.path, 'raw')]), isFalse);
    expect(await areFree([p.join(folder.path, 'JPG', '..', 'RAW')]), isFalse);
    Directory(raws).createSync();
    expect(await areFree([raws]), isFalse);
    final link = p.join(tempFolder().path, 'link');
    if (linkOrSkip(link, folder.path) == null) return;
    expect(await areFree([link]), isFalse);
    expect(await areFree([p.join(link, 'RAW')]), isFalse);
  });

  test('a shoot is its folder with RAW/ and JPG/', () async {
    final lock = await PathLock.ofShoot(folder);
    addTearDown(lock!.release);

    for (final name in ['', 'RAW', 'JPG']) {
      expect(await areFree([p.join(folder.path, name)]), isFalse);
    }
    expect(await areFree([p.join(folder.path, 'more')]), isTrue);
  });

  test('waits for another window, and no longer once that is gone', () async {
    // It locks the whole file, whichever path is meant.
    final Process other;
    try {
      other = await Process.start('python3', [
        '-c',
        'import fcntl, sys, time\n'
            'file = open(sys.argv[1], "a")\n'
            'fcntl.lockf(file, fcntl.LOCK_EX)\n'
            'print("locked", flush=True)\n'
            'time.sleep(60)',
        p.join(temp.path, 'photo-sorter.lock'),
      ]);
    } on ProcessException {
      return markTestSkipped('Needs Python');
    }
    addTearDown(other.kill);
    final said = await other.stdout.transform(utf8.decoder).first;
    expect(said, contains('locked'));
    expect(await areFree([folder.path]), isFalse);

    final waiting = PathLock.of([folder.path]);
    other.kill(ProcessSignal.sigkill);

    (await waiting)!.release();
  }, testOn: 'posix');
}
