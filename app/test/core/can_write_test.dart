@TestOn('!windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/can_write.dart';

import 'file_helpers.dart';

void main() {
  late Directory folder;

  setUp(() => folder = tempFolder());

  test('says so of a file, which stays what it is', () async {
    final taken = DateTime(2019, 5, 4, 12);
    for (final name in ['IMG_1.ARW', 'Été à Paris 🌅.JPG']) {
      final photo = put(folder, name, 'raw')..setLastModifiedSync(taken);

      expect(await canWrite(photo.path), isTrue, reason: name);
      expect(photo.lastModifiedSync(), taken);
      expect(photo.readAsStringSync(), 'raw');
    }
  });

  test('says no to one that is locked', () async {
    final photo = put(folder, 'IMG_1.ARW', 'raw');
    if (!lockOrSkip(photo)) return;

    expect(await canWrite(photo.path), isFalse);
  });

  test('says no where there is none, and makes none', () async {
    expect(await canWrite(p.join(folder.path, 'IMG_1.ARW')), isFalse);
    expect(treeOf(folder), isEmpty);
  });
}
