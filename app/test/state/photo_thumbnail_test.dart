import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/preview_cache.dart';

import '../core/raw_files.dart';

/// Dark, with a white square in the corner that is stored first.
int cornered(int column, int row) => column < 15 && row < 15 ? 255 : 20;

/// A RAW file around [preview].
Uint8List rawWith(Uint8List preview, {int orientation = 1}) => tiff(
      Ifd({
        0x0112: short(orientation),
        0x0201: Blob(preview),
        0x0202: long(preview.length),
      }),
    );

/// Looks at a thumbnail, the way an `Image` widget does.
class Viewer {
  Viewer(PhotoThumbnail thumbnail, {ImageDecoderCallback? decode}) {
    if (decode == null) {
      _stream = thumbnail.resolve(ImageConfiguration.empty);
    } else {
      final completer = imageCache.putIfAbsent(
        thumbnail,
        () => thumbnail.loadImage(thumbnail, decode),
      );
      _stream = ImageStream()..setCompleter(completer!);
    }
    _stream.addListener(_listener);
    // Not every test looks at the image, or at the reason for not having one.
    image.ignore();
  }

  late final ImageStream _stream;
  final _image = Completer<ui.Image>();
  late final _listener = ImageStreamListener(
    (info, _) => _image.complete(info.image),
    onError: (error, stack) => _image.completeError(error, stack),
  );

  Future<ui.Image> get image => _image.future;

  void leave() => _stream.removeListener(_listener);
}

/// Decodes one photo at a time, whenever the test says so.
class SlowDecoder {
  final _held = <Completer<void>>[];

  /// The widths of the photos in the order in which they were to be decoded.
  final started = <int>[];

  Future<ui.Codec> call(
    ui.ImmutableBuffer buffer, {
    ui.TargetImageSizeCallback? getTargetSize,
  }) async {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    started.add(descriptor.width);
    final hold = Completer<void>();
    _held.add(hold);
    await hold.future;
    return descriptor.instantiateCodec();
  }

  void release([int count = 1]) {
    for (var i = 0; i < count; i++) {
      _held.removeAt(0).complete();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('thumbnail_test');
    PreviewRepository().clear();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  PhotoPair photo({Uint8List? raw, Uint8List? jpg, String name = 'a'}) {
    File? write(String name, Uint8List? bytes) =>
        bytes == null ? null : (File('${dir.path}/$name')..writeAsBytesSync(bytes));
    return PhotoPair(
      stem: name,
      raw: write('$name.arw', raw),
      jpg: write('$name.jpg', jpg),
    );
  }

  Future<ui.Image> load(PhotoPair photo, {int extent = 256}) =>
      Viewer(PhotoThumbnail(photo, extent: extent)).image;

  (int, int) sizeOf(ui.Image image) => (image.width, image.height);

  /// Which corner of [image] is white.
  Future<String> whiteCorner(ui.Image image) async {
    final pixels = (await image.toByteData())!;
    int shade(int x, int y) => pixels.getUint8((y * image.width + x) * 4);
    final (right, bottom) = (image.width - 10, image.height - 10);
    return {
      'top left': shade(10, 10),
      'top right': shade(right, 10),
      'bottom left': shade(10, bottom),
      'bottom right': shade(right, bottom),
    }.entries.where((corner) => corner.value > 200).map((c) => c.key).join();
  }

  final stored = grayJpeg(512, 384, cornered);

  /// Breaks off before the picture itself, right behind its size.
  final noPicture = Uint8List.sublistView(stored, 0, 120);

  group('a thumbnail', () {
    test('has the shape of the photo and stands upright', () async {
      for (final (orientation, size, corner) in [
        (1, (256, 192), 'top left'),
        (3, (256, 192), 'bottom right'),
        (6, (192, 256), 'top right'),
        (8, (192, 256), 'bottom left'),
      ]) {
        final fromRaw = await load(photo(
          name: 'raw$orientation',
          raw: rawWith(stored, orientation: orientation),
        ));
        expect(sizeOf(fromRaw), size);
        expect(await whiteCorner(fromRaw), corner);

        final exif = exifBlock(orientation: orientation);
        final fromJpg = await load(photo(
          name: 'jpg$orientation',
          jpg: grayJpeg(512, 384, cornered, exif: exif),
        ));
        expect(sizeOf(fromJpg), size);
        expect(await whiteCorner(fromJpg), corner);
      }
    });

    test('is as large as asked for, but not larger than the photo', () async {
      final both = photo(raw: rawWith(stored), jpg: stored);
      expect(sizeOf(await load(both, extent: 96)), (96, 72));
      expect(sizeOf(await load(both, extent: 512)), (512, 384));
      expect(sizeOf(await load(both, extent: 2000)), (512, 384));
    });

    test('comes from the RAW of a pair', () async {
      final square = grayJpeg(400, 400, cornered);
      final pair = photo(
        raw: rawWith(stored),
        jpg: cameraJpg(square, [(smallerVersion, square)]),
      );
      expect(sizeOf(await load(pair)), (256, 192));
    });

    test('comes from the JPG when the RAW is of no help', () async {
      final square = grayJpeg(400, 400, cornered);
      for (final (name, raw) in [
        ('no preview', filler(3000)),
        ('a preview that cannot be decoded', rawWith(noPicture)),
        ('no such file', null),
      ]) {
        final pair = photo(name: name, raw: raw, jpg: square);
        final image = await load(PhotoPair(
          stem: name,
          raw: File('${dir.path}/$name.arw'),
          jpg: pair.jpg,
        ));
        expect(sizeOf(image), (256, 256), reason: name);
      }
    });

    test('comes from the smaller version in a JPG', () async {
      // All of the photo is dark, so the white corner is the smaller version's.
      final dark = grayJpeg(2048, 1536, (_, _) => 20,
          exif: exifBlock(orientation: 6));
      final jpg = cameraJpg(dark, [(smallerVersion, stored)]);
      final image = await load(photo(jpg: jpg));
      expect(sizeOf(image), (192, 256));
      expect(await whiteCorner(image), 'top right');
    });

    test('comes from all of a JPG when its smaller version cannot be decoded',
        () async {
      final whole = grayJpeg(2048, 1536, cornered);
      final jpg = cameraJpg(whole, [(smallerVersion, noPicture)]);
      final image = await load(photo(jpg: jpg));
      expect(sizeOf(image), (256, 192));
      expect(await whiteCorner(image), 'top left');
    });

    test('comes from what there is of a JPG that was not copied to its end',
        () async {
      final whole = grayJpeg(2048, 1536, cornered);
      for (final (name, kept) in [
        ('all but its end', whole.length - 2),
        ('half of it', whole.length ~/ 2),
      ]) {
        final cut = Uint8List.sublistView(whole, 0, kept);
        final image = await load(photo(name: name, jpg: cut));
        expect(sizeOf(image), (256, 192), reason: name);
        expect(await whiteCorner(image), contains('top left'), reason: name);
      }
    });

    test('that cannot be made is an error, and stays one', () async {
      final empty = photo(raw: filler(3000));
      await expectLater(load(empty), throwsA(isA<StateError>()));
      photo(raw: rawWith(stored));
      await expectLater(load(empty), throwsA(isA<StateError>()));
      PreviewRepository().clear();
      expect(sizeOf(await load(empty)), (256, 192));
    });

    test('of a file that cannot be read may work the next time', () async {
      for (final missing in [
        PhotoPair(stem: 'a', raw: File('${dir.path}/a.arw')),
        PhotoPair(stem: 'b', jpg: File('${dir.path}/b.jpg')),
      ]) {
        await expectLater(load(missing), throwsA(anything));
        photo(name: missing.stem, raw: rawWith(stored), jpg: stored);
        expect(sizeOf(await load(missing)), (256, 192));
      }
    });
  });

  group('many thumbnails', () {
    /// A photo for each of [widths], by which they can be told apart.
    List<PhotoThumbnail> thumbnails(Iterable<int> widths) => [
          for (final width in widths)
            PhotoThumbnail(
              photo(
                name: '$width',
                raw: rawWith(grayJpeg(width, 8, (_, _) => 128)),
              ),
            ),
        ];

    /// Waits until [count] photos have come up, and then a little longer to see
    /// that there are no more.
    Future<void> comeUp(SlowDecoder decoder, int count) async {
      while (decoder.started.length < count) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(decoder.started, hasLength(count));
    }

    test('load a few at a time', () async {
      final decoder = SlowDecoder();
      for (final thumbnail in thumbnails([for (var i = 0; i < 9; i++) 1000 + i])) {
        Viewer(thumbnail, decode: decoder.call);
      }
      await comeUp(decoder, 4);
      expect(decoder.started, unorderedEquals([1000, 1001, 1002, 1003]));
      decoder.release();
      await comeUp(decoder, 5);
      expect(decoder.started.last, 1004);
      decoder.release(2);
      await comeUp(decoder, 7);
      expect(decoder.started.skip(5), unorderedEquals([1005, 1006]));
    });

    test('load the most recently requested first', () async {
      final decoder = SlowDecoder();
      for (final thumbnail in thumbnails([for (var i = 0; i < 8; i++) 1000 + i])) {
        Viewer(thumbnail, decode: decoder.call);
      }
      await comeUp(decoder, 4);
      for (final thumbnail in thumbnails([2000, 2001, 2002])) {
        Viewer(thumbnail, decode: decoder.call);
      }
      for (var count = 5; count <= 11; count++) {
        decoder.release();
        await comeUp(decoder, count);
      }
      expect(
        decoder.started.skip(4),
        [2000, 2001, 2002, 1004, 1005, 1006, 1007],
      );
    });

    test('are left out once they are off the screen', () async {
      final decoder = SlowDecoder();
      final all = thumbnails([for (var i = 0; i < 10; i++) 1000 + i]);
      final viewers = [
        for (final thumbnail in all) Viewer(thumbnail, decode: decoder.call),
      ];
      await comeUp(decoder, 4);
      for (final viewer in viewers.getRange(2, 9)) {
        viewer.leave();
      }
      decoder.release(4);
      await comeUp(decoder, 5);
      expect(decoder.started.last, 1009);
      decoder.release();

      // Back on screen: one that was left out and one that was not.
      Viewer(all[6], decode: decoder.call);
      Viewer(all[2], decode: decoder.call);
      await comeUp(decoder, 6);
      expect(decoder.started.last, 1006);
    });

    test('are not forgotten when memory runs low', () async {
      final decoder = SlowDecoder();
      for (final thumbnail in thumbnails([for (var i = 0; i < 5; i++) 1000 + i])) {
        Viewer(thumbnail, decode: decoder.call);
      }
      await comeUp(decoder, 4);
      imageCache.clear();
      decoder.release();
      await comeUp(decoder, 5);
      expect(decoder.started.last, 1004);
    });
  });

  group('another folder', () {
    test('has thumbnails of its own under the same paths', () async {
      final one = photo(jpg: grayJpeg(512, 384, cornered));
      final before = PhotoThumbnail(one);
      expect(PhotoThumbnail(one), before);
      expect(sizeOf(await Viewer(before).image), (256, 192));

      photo(jpg: grayJpeg(384, 512, cornered));
      expect(sizeOf(await load(one)), (256, 192));
      PreviewRepository().clear();
      expect(PhotoThumbnail(one), isNot(before));
      expect(sizeOf(await load(one)), (192, 256));
    });

    test('may be opened while thumbnails are loading', () async {
      final decoder = SlowDecoder();
      final one = PhotoThumbnail(photo(raw: rawWith(stored)));
      final viewer = Viewer(one, decode: decoder.call);
      while (decoder.started.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      PreviewRepository().clear();
      viewer.leave();
      decoder.release();
      // Nobody is there to take the image. That must not be an error.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(imageCache.containsKey(one), isFalse);
    });
  });
}
