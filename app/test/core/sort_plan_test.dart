import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/file_transfer.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

void main() {
  late Directory shoot;

  setUp(() => shoot = tempFolder());

  Future<SortPlan> plan([Directory? output]) =>
      planSort(input: shoot, output: output ?? shoot);

  test('counts what goes and what stays, touching nothing', () async {
    put(shoot, 'IMG_1.ARW', '12345');
    put(shoot, 'IMG_1.JPG', '123');
    put(shoot, 'IMG_1.xmp', '12');
    put(shoot, 'IMG_2.jpeg', '1');
    put(shoot, 'IMG_9.xmp', 'no photo of its own');
    put(shoot, 'notes.txt', 'text');
    put(shoot, 'C0001.MP4', 'video');
    put(shoot, 'sub/IMG_7.ARW', 'not directly inside');
    final before = treeOf(shoot);

    final result = await plan();

    expect(result.rawCount, 1);
    expect(result.jpgCount, 2);
    expect(result.sidecarCount, 1);
    expect(result.otherCount, 3);
    expect(result.totalBytes, 5 + 3 + 2 + 1);
    expect(result.nameClashes, 0);
    expect(result.alreadySorted, 0);
    expect(treeOf(shoot), before);
    expect(Directory(p.join(shoot.path, 'RAW')).existsSync(), isFalse);
  });

  test('links are other files, macOS metadata files are not mentioned',
      () async {
    put(shoot, 'IMG_1.ARW');
    put(shoot, '._IMG_1.ARW');
    put(shoot, '.DS_Store');
    put(shoot, 'sub/IMG_2.ARW');
    if (linkOrSkip(p.join(shoot.path, 'IMG_2.ARW'), 'sub/IMG_2.ARW') == null) {
      return;
    }
    // A link to a folder is a folder to the person looking at it.
    Link(p.join(shoot.path, 'latest')).createSync('sub');

    final result = await plan();

    expect(result.photoCount, 1);
    expect(result.otherCount, 1);
  });

  test('files that the app made are not mentioned', () async {
    put(shoot, 'IMG_1.ARW');
    // Damaged twice, which leaves the decisions and both damaged files.
    for (final damaged in ['{"IMG_1":"keep","IMG_2":"sk', '{"IMG_1":"ke']) {
      put(shoot, cullSessionFileName, damaged);
      expect((await CullSession.load(shoot)).loadIssue, isNotNull);
    }
    put(shoot, p.basename(temporaryPath(shoot.path)));
    expect(treeOf(shoot), hasLength(5));
    expect((await plan()).otherCount, 0);

    put(shoot, 'cull_session.json.bak', 'made by the person');
    put(shoot, 'my cull_session.json', 'so is this');
    put(shoot, 'cull_session.damaged (1).txt', 'and this');
    expect((await plan()).otherCount, 3);
  });

  test('photos that are already sorted are counted apart', () async {
    put(shoot, 'RAW/IMG_1.ARW');
    put(shoot, 'RAW/._IMG_1.ARW');
    put(shoot, 'JPG/IMG_1.JPG');
    put(shoot, 'JPG/IMG_2.JPG');
    put(shoot, 'JPG/notes.txt');

    final result = await plan();

    expect(result.isEmpty, isTrue);
    expect(result.alreadySorted, 3);
  });

  test('names in use at the destination are counted, whatever their case',
      () async {
    final out = tempFolder();
    put(shoot, 'IMG_1.ARW', 'a');
    put(shoot, 'IMG_1.JPG', 'b');
    put(shoot, 'IMG_2.ARW', 'c');
    put(shoot, 'IMG_3.ARW', 'd');
    put(out, 'RAW/IMG_1.ARW', 'same or not, the name is taken');
    put(out, 'RAW/img_2.arw', 'x');
    put(out, 'JPG/IMG_3.ARW', 'not where RAWs go');

    final result = await plan(out);

    expect(result.nameClashes, 2);
  });

  test('a destination that does not exist yet is empty', () async {
    put(shoot, 'IMG_1.ARW');
    final out = Directory(p.join(shoot.path, 'later'));

    final result = await plan(out);

    expect(result.rawCount, 1);
    expect(result.nameClashes, 0);
    expect(out.existsSync(), isFalse);
  });

  test('a folder that cannot be read is an error', () async {
    await expectLater(
      planSort(
        input: Directory(p.join(shoot.path, 'missing')),
        output: shoot,
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('edits whose photo is sorted already belong to the sort', () async {
    put(shoot, 'IMG_1.ARW', '1');
    put(shoot, 'IMG_1.xmp', '22');
    put(shoot, 'RAW/IMG_2.ARW');
    put(shoot, 'IMG_2.xmp', '333');
    put(shoot, 'JPG/IMG_3.JPG');
    put(shoot, 'IMG_3.JPG.xmp', '4444');
    put(shoot, 'IMG_4.xmp', 'no photo of its own');

    final inPlace = await plan();
    expect(inPlace.photoCount, 1);
    expect(inPlace.sidecarCount, 3);
    expect(inPlace.totalBytes, 1 + 2 + 3 + 4);
    expect(inPlace.otherCount, 1);

    // Copying does not touch photos that were sorted before, or their edits.
    final elsewhere = await plan(tempFolder());
    expect(elsewhere.sidecarCount, 1);
    expect(elsewhere.totalBytes, 1 + 2);
    expect(elsewhere.otherCount, 3);
  });

  test('describes what the sort then does', () async {
    for (var i = 1; i <= 5; i++) {
      put(shoot, 'IMG_$i.ARW');
      put(shoot, 'IMG_$i.JPG');
      put(shoot, 'IMG_$i.xmp');
    }
    put(shoot, 'RAW/IMG_6.ARW');
    put(shoot, 'IMG_6.xmp');
    final expected = await plan();

    final result =
        await sortPhotos(input: shoot, output: shoot, includeSidecars: true);

    expect(result.rawCount, expected.rawCount);
    expect(result.jpgCount, expected.jpgCount);
    expect(result.sidecarCount, expected.sidecarCount);
    expect(result.total, expected.photoCount);
    final after = await plan();
    expect(after.alreadySorted, expected.photoCount + 1);
    expect(after.sidecarCount, 0);
    expect(after.otherCount, 0);
  });
}
