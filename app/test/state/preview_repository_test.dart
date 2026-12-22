import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/exif_reader.dart';
import 'package:photo_sorter/state/preview_cache.dart';

import '../core/raw_files.dart';

/// A picture of 3 by 2 pixels that is not a JPEG.
Uint8List bitmap() => joined([
      'BM'.codeUnits,
      u32(78, Endian.little), u32(0), u32(54, Endian.little), //
      u32(40, Endian.little), u32(3, Endian.little), u32(2, Endian.little),
      u16(1, Endian.little), u16(24, Endian.little), Uint8List(24),
      Uint8List(24), // Two rows of three pixels, each padded to 12 bytes.
    ]);

// No binding is set up on purpose: everything here has to work without one.
void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('repository_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  String write(String name, Uint8List bytes) =>
      (File('${dir.path}/$name')..writeAsBytesSync(bytes)).path;

  (int, int)? sizeOf(PreviewData? data) =>
      data == null ? null : (data.width, data.height);

  group('PreviewRepository', () {
    late PreviewRepository repository;
    setUp(() => repository = PreviewRepository());

    test('gives the size as displayed', () async {
      final raw = write('a.arw', arw());
      final portrait = write('b.ARW', arw(orientation: 6));
      final upsideDown = write('c.nef', nef(orientation: 3));
      final jpg = write('d.jpg', jpeg(full));
      final jpgPortrait =
          write('e.JPG', jpeg(full, exif: exifBlock(orientation: 8)));
      expect(sizeOf(await repository.load(raw)), (6000, 4000));
      expect(sizeOf(await repository.load(portrait)), (4000, 6000));
      expect(sizeOf(await repository.load(upsideDown)), (6000, 4000));
      expect(sizeOf(await repository.load(jpg)), (6000, 4000));
      expect(sizeOf(await repository.load(jpgPortrait)), (4000, 6000));
    });

    test('returns a JPG byte for byte', () async {
      final photo = jpeg(full, exif: exifBlock(orientation: 6));
      expect((await repository.load(write('a.jpg', photo)))!.bytes, photo);
    });

    test('knows other pictures by their content', () async {
      final data = await repository.load(write('a.jpg', bitmap()));
      expect(sizeOf(data), (3, 2));
    });

    test('remembers that there is no preview', () async {
      final empty = write('a.jpg', Uint8List(0));
      final noPicture = write('b.jpg', filler(5000));
      final noPreview = write('c.cr2', filler(5000));
      for (final path in [empty, noPicture, noPreview]) {
        expect(await repository.load(path), isNull);
        expect(repository.peek(path)!.value, isNull);
      }
    });

    test('reads a file once for all who ask', () async {
      final path = write('a.arw', arw());
      final first = repository.load(path);
      final second = repository.load(path);
      expect(repository.peek(path), isNull);
      final data = await first;
      expect(await second, same(data));

      // From then on it is remembered.
      File(path).deleteSync();
      expect(await repository.load(path), same(data));
      expect(repository.peek(path)!.value, same(data));
    });

    test('reports a file that cannot be read, and tries again', () async {
      for (final name in ['a.arw', 'a.jpg']) {
        final path = '${dir.path}/$name';
        final (first, second) = (repository.load(path), repository.load(path));
        await expectLater(first, throwsA(isA<FileSystemException>()));
        await expectLater(second, throwsA(isA<FileSystemException>()));
        expect(repository.peek(path), isNull);

        write(name, name == 'a.arw' ? arw() : jpeg(full));
        expect(sizeOf(await repository.load(path)), (6000, 4000));
      }
    });

    test('forgets everything when cleared', () async {
      final path = write('a.jpg', jpeg(full));
      await repository.load(path);
      write('a.jpg', jpeg(medium));
      expect(sizeOf(await repository.load(path)), (6000, 4000));

      repository.clear();
      expect(repository.peek(path), isNull);
      expect(sizeOf(await repository.load(path)), (1616, 1080));
    });

    test('keeps nothing of a load that was cleared while it ran', () async {
      final path = write('a.jpg', jpeg(full));
      final before = repository.load(path);
      repository.clear();
      final after = repository.load(path);
      expect(after, isNot(same(before)));
      await before;
      // Still the one that was started after clearing.
      expect(repository.peek(path)?.value, anyOf(isNull, same(await after)));
      expect(repository.peek(path)!.value, same(await after));

      final other = write('b.jpg', jpeg(full));
      final running = repository.load(other);
      repository.clear();
      await running;
      expect(repository.peek(other), isNull);
    });
  });

  group('providers', () {
    late ProviderContainer container;
    setUp(() {
      container = ProviderContainer();
      addTearDown(container.dispose);
    });

    test('have a preview at once when it is known', () async {
      final path = write('a.arw', arw());
      expect(container.read(previewProvider(path)).isLoading, isTrue);
      await container.read(previewRepositoryProvider).load(path);
      await container.pump();

      final again = container.read(previewProvider(path));
      expect(again.isLoading, isFalse);
      expect(sizeOf(again.value), (6000, 4000));
    });

    test('report an unreadable file right away', () async {
      final path = '${dir.path}/missing.arw';
      final states = <AsyncValue<PreviewData?>>[];
      container.listen(previewProvider(path), (_, now) => states.add(now));
      await expectLater(
        container.read(previewProvider(path).future),
        throwsA(isA<FileSystemException>()),
      );
      expect(states.last.hasError, isTrue);
      expect(states.last.isLoading, isFalse);
    });

    test('load again what is on screen when the folder changes', () async {
      final path = write('a.jpg', jpeg(full, exif: exifBlock(model: 'One')));
      final previews = <AsyncValue<PreviewData?>>[];
      final details = <AsyncValue<ExifSummary?>>[];
      container
        ..listen(previewProvider(path), (_, now) => previews.add(now))
        ..listen(exifProvider(path), (_, now) => details.add(now));
      await container.read(previewProvider(path).future);
      await container.read(exifProvider(path).future);

      write('a.jpg', jpeg(medium, exif: exifBlock(model: 'Two')));
      previews.clear();
      details.clear();
      container.read(previewRepositoryProvider).clear();
      final preview = await container.read(previewProvider(path).future);
      final exif = await container.read(exifProvider(path).future);
      expect(sizeOf(preview), (1616, 1080));
      expect(exif!.camera, 'Two');

      // Until then a widget shows that it is loading, not the other photo.
      String shown(AsyncValue<Object?> state) => state.when(
            data: (_) => 'data',
            error: (_, _) => 'error',
            loading: () => 'loading',
          );
      expect(previews.map(shown), ['loading', 'data']);
      expect(details.map(shown), ['loading', 'data']);
    });
  });
}
