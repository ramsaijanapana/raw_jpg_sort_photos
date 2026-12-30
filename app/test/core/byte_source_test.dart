import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/raw_preview/byte_source.dart';

import 'raw_files.dart';

void main() {
  final content = Uint8List.fromList(
    [for (var i = 0; i < 100000; i++) (i * 7 + i ~/ 256) & 0xFF],
  );

  test('a file reads the same as the bytes in it', () {
    final memory = MemorySource(content);
    final file = FileSource(CountingFile(content));
    expect(file.length, memory.length);
    final random = Random(1);
    for (var i = 0; i < 2000; i++) {
      final offset = random.nextInt(content.length);
      final count = random.nextInt(i.isEven ? 40 : 40000);
      expect(file.read(offset, count), memory.read(offset, count));
    }
    // From the very start to the very end.
    expect(file.read(0, content.length), content);
    expect(file.read(content.length - 1, 1), [content.last]);
  });

  test('bytes outside the file are answered with null', () {
    for (final source in [
      MemorySource(content),
      FileSource(CountingFile(content)),
    ]) {
      const huge = 0x7FFFFFFFFFFFFFFF;
      for (final (offset, count) in [
        (-1, 4),
        (0, -1),
        (0, content.length + 1),
        (content.length, 1),
        (content.length - 1, 2),
        (huge, 1),
        (1, huge),
        (huge, huge),
        (-huge, huge),
      ]) {
        expect(source.read(offset, count), isNull, reason: '$offset, $count');
      }
    }
    expect(FileSource(CountingFile(Uint8List(0))).read(0, 1), isNull);
  });

  test('small reads that lie together cost one trip to the disk', () {
    final file = CountingFile(content);
    final source = FileSource(file);
    for (var offset = 0; offset < 12000; offset += 12) {
      source.read(offset, 12);
    }
    expect(file.reads, 1);
    expect(file.bytesRead, lessThan(20000));
  });

  test('a large read fetches exactly what was asked for', () {
    final file = CountingFile(content);
    expect(FileSource(file).read(30000, 60000), hasLength(60000));
    expect(file.reads, 1);
    expect(file.bytesRead, 60000);
  });

  test('a file that shrinks while it is read is an error', () {
    final dir = Directory.systemTemp.createTempSync('byte_source_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = File('${dir.path}/photo.ARW')..writeAsBytesSync(content);
    final file = path.openSync();
    addTearDown(file.closeSync);
    final source = FileSource(file);
    path.writeAsBytesSync(Uint8List(100));
    expect(() => source.read(50000, 10), throwsA(isA<FileSystemException>()));
  });
}
