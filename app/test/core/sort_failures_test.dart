import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

/// Files, folders and drives that let a sort down.
void main() {
  late Directory shoot;

  setUp(() => shoot = tempFolder());

  File fileAt(Directory folder, String name) =>
      File(p.joinAll([folder.path, ...name.split('/')]));

  group('one bad file', () {
    test('does not stop the others', () async {
      final out = tempFolder();
      for (final name in ['A.ARW', 'B.ARW', 'C.ARW', 'D.ARW']) {
        put(shoot, name);
      }

      final result = await sortPhotos(
        input: shoot,
        output: out,
        onProgress: (progress) {
          final file = fileAt(shoot, progress.fileName);
          if (progress.fileName == 'B.ARW') file.deleteSync();
          if (progress.fileName == 'C.ARW') {
            file.deleteSync();
            Directory(file.path).createSync();
          }
        },
      );

      expect(result.rawCount, 2);
      expect(result.stoppedReason, isNull);
      expect(
        {for (final f in result.failures) p.basename(f.path): f.reason},
        {
          'B.ARW': 'The file is no longer there',
          'C.ARW': 'The file can’t be read',
        },
      );
      expect(treeOf(out).keys, unorderedEquals(['RAW/A.ARW', 'RAW/D.ARW']));
    });

    test('a file where the JPG folder belongs only affects the JPGs',
        () async {
      final out = tempFolder();
      put(shoot, 'A.ARW');
      put(shoot, 'A.JPG');
      put(shoot, 'B.ARW');
      put(out, 'JPG', 'i am a file');

      final result = await sortPhotos(input: shoot, output: out);

      expect(result.rawCount, 2);
      expect(result.failures.map((f) => p.basename(f.path)), ['A.JPG']);
      expect(result.failures.single.reason, contains('JPG'));
      expect(treeOf(out)['JPG'], 'i am a file');
    });

    test('a folder that refuses files is named as the reason', () async {
      final out = tempFolder();
      put(shoot, 'A.ARW');
      if (!makeReadOnly(out)) {
        return markTestSkipped('Folders can’t be made read-only here');
      }

      final result = await sortPhotos(input: shoot, output: out);

      expect(result.failures.single.reason, 'This folder can’t be written to');
      expect(treeOf(out), isEmpty);
    });

    test('is not copied instead when it cannot be moved', () async {
      put(shoot, 'A.ARW');
      put(shoot, 'RAW', 'i am a file');
      final before = treeOf(shoot);

      final result = await sortPhotos(input: shoot, output: shoot);

      expect(result.failures, hasLength(1));
      expect(result.moves, isEmpty);
      expect(treeOf(shoot), before);
    });

    test('a locked photo stays, and the reason says so', () async {
      final locked = put(shoot, 'A.ARW');
      put(shoot, 'B.ARW');
      if (!lockOrSkip(locked)) return;

      final result = await sortPhotos(input: shoot, output: shoot);

      expect(result.rawCount, 1);
      expect(result.failures.single.path, locked.path);
      expect(result.failures.single.reason, 'The file is locked');
      expect(treeOf(shoot).keys, unorderedEquals(['A.ARW', 'RAW/B.ARW']));
    });

    test('a photo whose new folder has just gone stays, in plain words',
        () async {
      for (var i = 1; i <= 4; i++) {
        put(shoot, 'IMG_$i.ARW');
      }

      final result = await sortPhotos(
        input: shoot,
        output: shoot,
        onProgress: (progress) {
          if (progress.current == 3) {
            Directory(p.join(shoot.path, 'RAW'))
                .renameSync(p.join(shoot.path, 'mine now'));
          }
        },
      );

      expect(result.rawCount, 2);
      expect(
        result.failures.map((f) => f.reason),
        everyElement('The folder it belongs in is no longer there'),
      );
      expect(
        treeOf(shoot).keys,
        unorderedEquals([
          'mine now/IMG_1.ARW',
          'mine now/IMG_2.ARW',
          'IMG_3.ARW',
          'IMG_4.ARW',
        ]),
      );
    });

    test('a RAW that cannot come along keeps its edits', () async {
      final out = tempFolder();
      put(shoot, 'A.ARW');
      put(shoot, 'A.JPG');
      put(shoot, 'A.xmp');

      final result = await sortPhotos(
        input: shoot,
        output: out,
        includeSidecars: true,
        onProgress: (progress) {
          if (progress.fileName == 'A.ARW') fileAt(shoot, 'A.ARW').deleteSync();
        },
      );

      expect(result.failures, hasLength(1));
      expect(result.sidecarCount, 0);
      expect(treeOf(out).keys, ['JPG/A.JPG']);
    });
  });

  group('a full disk', () {
    test('stops the sort, says so and leaves only whole photos', () async {
      final out = smallDisk(300);
      if (out == null) return markTestSkipped('Needs a disk of its own');
      final photo = 'x' * 100 * 1024;
      for (var i = 1; i <= 6; i++) {
        put(shoot, 'IMG_$i.ARW', '$photo$i');
      }
      final originals = treeOf(shoot);

      final result = await sortPhotos(input: shoot, output: out);

      expect(result.stoppedReason, contains('full'));
      expect(result.failures, hasLength(1));
      expect(result.failures.single.reason, 'The disk is full');
      expect(result.rawCount, inInclusiveRange(1, 3));
      final copies = treeOf(out);
      expect(copies, hasLength(result.rawCount));
      for (final MapEntry(key: name, value: content) in copies.entries) {
        expect(content, originals[p.basename(name)]);
      }
      expect(treeOf(shoot), originals);
    });
  });

  group('a drive that is unplugged', () {
    for (final gone in ['photos', 'destination']) {
      test('stops the sort when it held the $gone', () async {
        final out = tempFolder();
        for (var i = 1; i <= 50; i++) {
          put(shoot, 'IMG_$i.ARW');
        }
        final drive = gone == 'photos' ? shoot : out;

        final result = await sortPhotos(
          input: shoot,
          output: out,
          onProgress: (progress) {
            if (progress.current == 3) drive.renameSync('${drive.path}-away');
          },
        );
        Directory('${drive.path}-away').renameSync(drive.path);

        expect(result.stoppedReason, contains(gone));
        expect(result.failures, isNotEmpty);
        expect(result.total, 50);
        // The second copy may not have been safe on the disk yet.
        expect(result.rawCount, inInclusiveRange(1, 2));
        final photos = treeOf(out).keys.where((name) => name.endsWith('.ARW'));
        expect(photos, hasLength(result.rawCount));
      }, skip: gone == 'destination' ? cannotRenameWhileCopying : null);
    }

    test('is not taken to hold different photos', () async {
      final out = tempFolder();
      for (var i = 1; i <= 5; i++) {
        put(shoot, 'IMG_$i.ARW');
        put(out, 'RAW/IMG_$i.ARW', 'content of IMG_$i.ARW');
      }

      final result = await sortPhotos(
        input: shoot,
        output: out,
        onProgress: (progress) {
          if (progress.current == 3) out.renameSync('${out.path}-away');
        },
      );
      Directory('${out.path}-away').renameSync(out.path);

      expect(result.stoppedReason, contains('destination'));
      expect(result.conflicts, isEmpty);
      expect(result.alreadyThere, 2);
      expect(
        result.failures.single.reason,
        'The folder it belongs in is no longer there',
      );
    });
  });

  group('a sort that cannot start', () {
    test('throws and creates nothing', () async {
      final out = Directory(p.join(tempFolder().path, 'out'));

      await expectLater(
        sortPhotos(
          input: Directory(p.join(shoot.path, 'missing')),
          output: out,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(out.existsSync(), isFalse);
    });

    test('throws when the destination cannot be created', () async {
      put(shoot, 'A.ARW');
      final blocker = put(tempFolder(), 'file');

      await expectLater(
        sortPhotos(
          input: shoot,
          output: Directory(p.join(blocker.path, 'out')),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(treeOf(shoot), hasLength(1));
    });
  });

  group('RAW/ on another drive', () {
    test('photos are moved there with their dates, and back', () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final taken = DateTime(2019, 5, 4, 12);
      put(shoot, 'A.ARW', 'raw').setLastModifiedSync(taken);
      put(shoot, 'A.JPG', 'jpg');
      if (linkOrSkip(p.join(shoot.path, 'RAW'), other.path) == null) return;

      final result = await sortPhotos(input: shoot, output: shoot);

      expect(result.failures, isEmpty);
      expect(result.moved, isTrue);
      expect(treeOf(other), {'A.ARW': 'raw'});
      expect(fileAt(other, 'A.ARW').lastModifiedSync(), taken);
      expect(fileAt(shoot, 'A.ARW').existsSync(), isFalse);

      final undo = await undoSort(result);

      expect(undo.restored, 2);
      expect(undo.failures, isEmpty);
      expect(treeOf(other), isEmpty);
      expect(treeOf(shoot), {
        'A.ARW': 'raw',
        'A.JPG': 'jpg',
        'RAW': '-> ${other.path}',
      });
      expect(fileAt(shoot, 'A.ARW').lastModifiedSync(), taken);
    });

    test('a locked photo is copied, and the reason says why it is still here',
        () async {
      final other = folderOnOtherDrive();
      if (other == null) return markTestSkipped('Needs a second drive');
      final locked = put(shoot, 'A.ARW', 'raw');
      if (linkOrSkip(p.join(shoot.path, 'RAW'), other.path) == null) return;
      if (!lockOrSkip(locked)) return;

      final result = await sortPhotos(input: shoot, output: shoot);

      expect(result.moves, isEmpty);
      expect(
        result.failures.single.reason,
        'It was copied, but the original is locked',
      );
      expect(locked.readAsStringSync(), 'raw');
      expect(treeOf(other), {'A.ARW': 'raw'});
    });

    test('a full drive leaves the original in place', () async {
      final other = smallDisk(100);
      if (other == null) return markTestSkipped('Needs a disk of its own');
      put(shoot, 'A.ARW', 'x' * 300 * 1024);
      Link(p.join(shoot.path, 'RAW')).createSync(other.path);
      final before = treeOf(shoot);

      final result = await sortPhotos(input: shoot, output: shoot);

      expect(result.stoppedReason, contains('full'));
      expect(result.moves, isEmpty);
      expect(treeOf(shoot), before);
      expect(treeOf(other), isEmpty);
    });
  });
}
