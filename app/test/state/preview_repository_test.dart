import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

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

    test('agrees with the decoder about how a JPG is turned', () async {
      // The decoder does the turning. A photo for which the app expects another
      // shape is squeezed into that.
      final photo = grayJpeg(512, 384, (_, _) => 128);
      Uint8List block(List<int> content, {int fill = 0}) => joined([
            [0xFF, 0xE1, ...u16(content.length + 8)],
            [...'Exif\x00'.codeUnits, fill],
            content,
          ]);
      Uint8List withBlocks(List<Uint8List> blocks) => joined([
            Uint8List.sublistView(photo, 0, 2),
            ...blocks,
            Uint8List.sublistView(photo, 2),
          ]);

      for (final endian in [Endian.little, Endian.big]) {
        Uint8List saying(Value orientation) =>
            tiff(Ifd({0x0112: orientation}), endian: endian);
        Value shorts(int count) => Value(3, count,
            (endian, _) => [for (var i = 0; i < count; i++) ...u16(6, endian)]);
        final twice = tiff(
          Ifd({0x0111: short(6), 0x0112: short(1)}),
          endian: endian,
        )..setAll(10, u16(0x0112, endian));
        final details = tiff(
          Ifd({
            0x8769: [
              Ifd({0x0112: short(6)}),
            ],
          }),
          endian: endian,
        );
        final whole = saying(short(6));
        final nothing = tiff(Ifd({0x0110: text('A')}), endian: endian);

        for (final (what, blocks, isTurned) in [
          ('one short number', [block(whole)], true),
          ('a long number', [block(saying(long(6)))], false),
          ('a byte', [block(saying(Value(1, 1, (_, _) => [6])))], false),
          ('two short numbers', [block(saying(shorts(2)))], false),
          ('a number that means nothing', [block(saying(short(9)))], false),
          ('two fields, the first with a turn', [block(twice)], true),
          ('a field among the exposure details', [block(details)], true),
          ('a name with another end', [block(whole, fill: 0xFF)], true),
          ('the second of two blocks', [block(nothing), block(whole)], false),
          ('the second block, after an empty one', [block([]), block(whole)], true),
          (
            'the second block, after one that is damaged',
            [block(Uint8List(20)), block(whole)],
            false,
          ),
          (
            'a field that goes beyond its block',
            [block(Uint8List.sublistView(whole, 0, whole.length - 6))],
            false,
          ),
        ]) {
          final bytes = withBlocks(blocks);
          final reason = '$what, ${endian == Endian.big ? 'MM' : 'II'}';
          final descriptor = await ui.ImageDescriptor.encoded(
            await ui.ImmutableBuffer.fromUint8List(bytes),
          );
          expect(descriptor.width, isTurned ? 384 : 512, reason: reason);
          expect(
            sizeOf(await repository.load(write('$reason.jpg', bytes))),
            (descriptor.width, descriptor.height),
            reason: reason,
          );
        }
      }
    });

    test('returns a JPG byte for byte', () async {
      final photo = jpeg(full, exif: exifBlock(orientation: 6));
      expect((await repository.load(write('a.jpg', photo)))!.bytes, photo);
    });

    test('has something to show of a JPG that was not copied to its end',
        () async {
      final photo = grayJpeg(512, 384, (_, _) => 200);
      for (final (what, kept) in [
        ('all but its end', photo.length - 2),
        ('half of it', photo.length ~/ 2),
      ]) {
        final cut = Uint8List.sublistView(photo, 0, kept);
        final space = Uint8List(photo.length - kept);
        for (final bytes in [cut, joined([cut, space])]) {
          final data = await repository.load(write('$what.jpg', bytes));
          expect(sizeOf(data), (512, 384), reason: what);
          final codec = await ui.instantiateImageCodec(data!.bytes);
          final image = (await codec.getNextFrame()).image;
          final pixels = (await image.toByteData())!;
          expect(pixels.getUint8(0), closeTo(200, 2), reason: what);
          repository.clear();
        }
      }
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

    test('gives back memory without disturbing anybody', () async {
      final (known, other) =
          (write('a.jpg', jpeg(full)), write('b.jpg', jpeg(full)));
      final before = await repository.load(known);
      final running = repository.load(other);
      repository.releaseMemory();
      expect(repository.peek(known), isNull);
      expect(repository.load(other), same(running));
      expect(sizeOf(await running), (6000, 4000));
      final after = await repository.load(known);
      expect(after, isNot(same(before)));
      expect(after!.bytes, before!.bytes);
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

    test('read two exposures at a time, the ones asked for last first',
        () async {
      // Whoever opens a pipe has to wait until its other end is opened too.
      final pipes = [for (var i = 0; i < 6; i++) '${dir.path}/$i.arw'];
      expect(Process.runSync('mkfifo', pipes).exitCode, 0);
      addTearDown(() {
        for (final pipe in pipes) {
          File(pipe).openSync(mode: FileMode.write).closeSync();
        }
      });

      /// The photos that were read, whether or not anybody still waited.
      final read = <int>{};

      /// Lets the reading of these photos go on, now or once it begins.
      void answer(List<int> photos) {
        for (final i in photos) {
          File(pipes[i]).open(mode: FileMode.writeOnly).then((end) {
            read.add(i);
            end.closeSync();
          });
        }
      }

      /// The photos that somebody got the exposure of, in that order.
      final shown = <int>[];
      List<ProviderSubscription<AsyncValue<ExifSummary?>>> show(
        List<int> photos,
      ) =>
          [
            for (final i in photos)
              container.listen(exifProvider(pipes[i]), (_, exposure) {
                if (!exposure.isLoading) shown.add(i);
              }),
          ];

      /// Until [count] of them are shown, and a little longer.
      Future<void> wait(int count) async {
        for (var i = 0; i < 500 && shown.length < count; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      final before = show([0, 1, 2]);
      answer([2]);
      await wait(0);
      expect(read, isEmpty, reason: 'the first two hold it up');

      for (final photo in before) {
        photo.close();
      }
      show([3, 4]);
      await wait(0);
      show([5]);
      answer([3, 4, 5]);
      await wait(0);
      expect(read, isEmpty, reason: 'nobody can call off the first two');

      answer([0]);
      await wait(3);
      expect(shown, [5, 3, 4]);
      expect(read, {0, 3, 4, 5}, reason: '2 is no longer on the screen');

      show([2]);
      await wait(4);
      expect(shown.last, 2);
    }, skip: Platform.isWindows ? 'It has no such pipes.' : false);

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
