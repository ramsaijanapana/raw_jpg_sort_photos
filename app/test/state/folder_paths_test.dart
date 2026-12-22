import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/state/folder_paths.dart';

import 'state_support.dart';

void main() {
  late String shoot;

  setUp(() => shoot = tempFolder().resolveSymbolicLinksSync());

  test('a folder is the same whichever way leads there, even once it is gone',
      () async {
    final link = linkOrSkip(p.join(tempFolder().path, 'link'), shoot);
    if (link == null) return;
    expect(await realPath('$shoot/'), shoot);
    expect(await realPath(link.path), shoot);
    expect(await realPath(p.join(link.path, 'RAW')), p.join(shoot, 'RAW'));
    Directory(shoot).deleteSync();
    expect(await realPath(p.join(shoot, 'RAW/')), p.join(shoot, 'RAW'));
  });

  test('photos are shared with the folders that sorting makes, no others',
      () async {
    final raw = p.join(shoot, 'RAW');
    expect(await sharePhotos(shoot, shoot), isTrue);
    expect(await sharePhotos(shoot, raw), isTrue);
    expect(await sharePhotos(raw, shoot), isTrue);
    expect(await sharePhotos(raw, p.join(shoot, 'JPG')), isFalse);
    expect(await sharePhotos(shoot, p.join(shoot, 'Selects')), isFalse);
    expect(await sharePhotos(shoot, p.dirname(shoot)), isFalse);
  });
}
