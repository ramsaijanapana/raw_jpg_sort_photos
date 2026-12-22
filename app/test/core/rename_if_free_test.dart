import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/rename_if_free.dart';

import 'file_helpers.dart';

void main() {
  late Directory from;
  late Directory to;

  setUp(() {
    from = tempFolder();
    to = tempFolder();
  });

  Future<bool> rename(String name, String target) =>
      renameIfFree(p.join(from.path, name), p.join(to.path, target));

  test('renames a file to a free name, whatever is in the name', () async {
    const names = ['IMG_1.ARW', 'Été à Paris.JPG', '海辺 🌅.CR3', "it's (1).xmp"];
    for (final name in names) {
      put(from, name, name);

      expect(await rename(name, name), isTrue, reason: name);
    }
    expect(treeOf(from), isEmpty);
    expect(treeOf(to), {for (final name in names) name: name});
  });

  test('leaves both alone when the name is taken', () async {
    put(from, 'photo', 'ours');
    put(to, 'file', 'theirs');
    put(to, 'folder/file', 'theirs');
    final link = linkOrSkip(p.join(to.path, 'link'), 'leads nowhere');
    final before = treeOf(to);

    for (final taken in ['file', 'folder', if (link != null) 'link']) {
      expect(await rename('photo', taken), isFalse, reason: taken);
    }
    expect(treeOf(from), {'photo': 'ours'});
    expect(treeOf(to), before);
  });

  test('minds case only as much as the drive does', () async {
    if (!ignoresCase(to)) return markTestSkipped('This drive minds case');
    put(from, 'IMG_1.ARW', 'ours');
    put(to, 'img_1.arw', 'theirs');

    expect(await rename('IMG_1.ARW', 'IMG_1.ARW'), isFalse);
    expect(treeOf(to), {'img_1.arw': 'theirs'});
  });

  test('changes nothing where a file cannot be renamed', () async {
    put(from, 'photo', 'ours');

    expect(await rename('missing', 'photo'), isFalse);
    expect(await rename('photo', 'missing/photo'), isFalse);
    if (folderOnOtherDrive() case final other?) {
      final target = p.join(other.path, 'photo');
      expect(await renameIfFree(p.join(from.path, 'photo'), target), isFalse);
      expect(treeOf(other), isEmpty);
    }
    expect(treeOf(from), {'photo': 'ours'});
    expect(treeOf(to), isEmpty);
  });

  test('never replaces what another program is just putting there', () async {
    const count = 1000;
    for (var i = 0; i < count; i++) {
      put(from, '$i', 'ours');
    }
    final folder = to.path;
    final theirs = Isolate.run(() => _takeNames(folder, count));

    final ours = <int>{
      for (var i = 0; i < count; i++)
        if (await rename('$i', '$i')) i,
    };

    expect(ours.intersection(await theirs), isEmpty);
    expect(
      treeOf(to),
      {for (var i = 0; i < count; i++) '$i': ours.contains(i) ? 'ours' : ''},
    );
    printOnFailure('${ours.length} of $count names were ours');
  });
}

/// Creates the files `0` to `count` in [folder] unless they are there, each at
/// about the time that somebody else does. Returns those that it created.
Set<int> _takeNames(String folder, int count) {
  final random = Random();
  final wait = Stopwatch()..start();
  final taken = <int>{};
  for (var i = 0; i < count; i++) {
    final previous = File(p.join(folder, '${i - 1}'));
    while (i > 0 && !previous.existsSync()) {}
    // Just long enough for a rename that looks first to have looked already.
    final micros = random.nextInt(600);
    wait.reset();
    while (wait.elapsedMicroseconds < micros) {}
    try {
      File(p.join(folder, '$i')).createSync(exclusive: true);
      taken.add(i);
    } on FileSystemException {
      // The other was faster.
    }
  }
  return taken;
}
