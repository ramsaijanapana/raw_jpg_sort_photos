import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/state/preview_cache.dart';
import 'package:photo_sorter/ui/review/stage_images.dart';

import 'harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const stage = Size(300, 150);
  late Map<String, Completer<PreviewData?>> reads;
  late PreviewData preview;
  late ProviderContainer container;
  late StageImages images;

  StageImages makeImages({int? seenBudget}) => StageImages(
        (path, onChange) => container.listen(
          previewProvider(path),
          (_, value) => onChange(value),
          fireImmediately: true,
        ),
        seenBudget: seenBudget,
      );

  setUp(() async {
    reads = {};
    preview = await makePreview(600, 400);
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        previewProvider.overrideWith(
          (_, path) => (reads[path] = Completer()).future,
        ),
      ],
    );
    images = makeImages();
    addTearDown(() {
      images.dispose();
      container.dispose();
    });
  });

  void want(List<String> paths, {bool full = false}) => images.update(
        [for (final path in paths) StageRequest(path, full: full)],
        stage: stage,
      );

  Future<void> wait() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  Future<void> finishReading(String path, [PreviewData? data]) async {
    reads[path]!.complete(data ?? preview);
    await wait();
  }

  test('decodes a photo to exactly the pixels it covers', () async {
    want(['a']);
    expect(images.photo('a').value.size, isNull);
    await finishReading('a');
    final photo = images.photo('a').value;
    expect(photo.size, const Size(600, 400));
    expect((photo.fitted!.width, photo.fitted!.height), (225, 150));
    expect(photo.full, isNull);
  });

  test('follows a new size of the stage', () async {
    want(['a']);
    await finishReading('a');
    images.update([const StageRequest('a')], stage: const Size(150, 150));
    await wait();
    final fitted = images.photo('a').value.fitted!;
    expect((fitted.width, fitted.height), (150, 100));
  });

  test('does not blow up a small preview', () async {
    want(['a']);
    await finishReading('a', await makePreview(60, 40));
    expect(images.photo('a').value.fitted!.width, 60);
  });

  test('has the photo on the stage ready before it reads another', () async {
    want(['a', 'b', 'c', 'd']);
    expect(reads.keys, ['a']);
    await finishReading('a');
    expect(images.photo('a').value.sharp, isTrue);
    expect(reads.keys, ['a', 'b', 'c'], reason: 'two at a time');
    await finishReading('b');
    expect(images.photo('b').value.sharp, isTrue);
    expect(reads.keys, ['a', 'b', 'c', 'd']);
  });

  test('photos left behind while they were read hold up nothing', () async {
    want(['a', 'b', 'c']);
    await finishReading('a');
    // Two slow reads are on their way when the person jumps elsewhere.
    want(['x', 'y']);
    expect(reads.keys, ['a', 'b', 'c', 'x']);
    await finishReading('x');
    expect(images.photo('x').value.sharp, isTrue);
    expect(reads.keys, ['a', 'b', 'c', 'x'], reason: 'b and c still count');
    await finishReading('b');
    await finishReading('y');
    expect(images.photo('y').value.sharp, isTrue);
  });

  test('racing through the shoot does not pile up reads', () async {
    for (final path in ['a', 'b', 'c', 'd', 'e']) {
      want([path]);
    }
    expect(reads.keys, ['a', 'b', 'c']);
    await finishReading('a');
    expect(reads.keys, ['a', 'b', 'c', 'e']);
    await finishReading('e');
    expect(images.photo('e').value.sharp, isTrue);
  });

  test('keeps a photo that is still wanted, and reads it only once', () async {
    want(['a', 'b']);
    await finishReading('a');
    await finishReading('b');
    final before = images.photo('b').value.fitted;
    reads.clear();
    want(['b', 'a']);
    await wait();
    expect(images.photo('b').value.fitted, same(before));
    expect(reads, isEmpty);
  });

  test('shows photos seen a moment ago without reading them again', () async {
    for (final path in ['a', 'b', 'c', 'd']) {
      want([path]);
      await finishReading(path);
    }
    reads.clear();
    for (final path in ['c', 'b', 'a', 'd']) {
      want([path]);
      expect(images.photo(path).value.fitted, isNotNull, reason: path);
    }
    await wait();
    expect(reads, isEmpty);
  });

  test('photos seen before hold on to neither file nor full size', () async {
    want(['a'], full: true);
    await finishReading('a');
    expect(images.photo('a').value.full, isNotNull);

    want(['b']);
    await finishReading('b');
    expect(images.photo('a').value.full, isNull);
    expect(images.photo('a').value.fitted, isNotNull);
    expect(container.exists(previewProvider('a')), isFalse);

    // It stays in sight while it is read again to be looked at closely.
    reads.clear();
    want(['a'], full: true);
    expect(reads.keys, ['a']);
    expect(images.photo('a').value.fitted, isNotNull);
    await finishReading('a');
    expect(images.photo('a').value.full!.width, 600);
    expect(images.photo('a').value.fitted, isNotNull);
  });

  test('a photo seen before is fitted to the stage as it is now', () async {
    for (final path in ['a', 'b']) {
      want([path]);
      await finishReading(path);
    }
    images.update([const StageRequest('a')], stage: const Size(150, 150));
    expect(images.photo('a').value.fitted!.width, 225);
    await finishReading('a');
    expect(images.photo('a').value.fitted!.width, 150);
  });

  test('forgets the photos seen longest ago when they get too many', () async {
    images = makeImages(seenBudget: 2 * 225 * 150 * 4);
    for (final path in ['a', 'b', 'c']) {
      want([path]);
      await finishReading(path);
    }
    // Seen again, so that b is the one seen longest ago.
    want(['a']);
    for (final path in ['d', 'e']) {
      want([path]);
      await finishReading(path);
    }
    bool isThere(String path) => images.photo(path).value.fitted != null;
    expect(
      {for (final path in ['a', 'b', 'c', 'd', 'e']) path: isThere(path)},
      {'a': true, 'b': false, 'c': false, 'd': true, 'e': true},
    );
  });

  test('says when there is nothing to show, and why', () async {
    want(['missing', 'unreadable', 'broken']);
    reads['missing']!.complete(null);
    await wait();
    reads['unreadable']!.completeError(StateError('gone'));
    await finishReading(
      'broken',
      PreviewData(bytes: Uint8List(8), width: 600, height: 400),
    );
    for (final (path, problem) in [
      ('missing', PhotoProblem.noPreview),
      ('unreadable', PhotoProblem.unreadable),
      ('broken', PhotoProblem.noPreview),
    ]) {
      expect(images.photo(path).value.problem, problem, reason: path);
    }
  });

  test('a photo that is read once more is decoded once more', () async {
    want(['a']);
    await finishReading(
      'a',
      PreviewData(bytes: Uint8List(8), width: 600, height: 400),
    );
    expect(images.photo('a').value.unavailable, isTrue);

    container.invalidate(previewProvider('a'));
    await wait();
    await finishReading('a');
    expect(images.photo('a').value.unavailable, isFalse);
    expect(images.photo('a').value.fitted!.width, 225);
  });

  test('decodes in full only what is looked at from close by', () async {
    want(['a', 'b'], full: true);
    await finishReading('a');
    await finishReading('b');
    expect(images.photo('a').value.full!.width, 600);
    expect(images.photo('b').value.full!.width, 600);

    // Zoomed out again, only the photo on the stage keeps it.
    want(['a', 'b']);
    expect(images.photo('a').value.full, isNotNull);
    expect(images.photo('b').value.full, isNull);
    expect(images.photo('b').value.sharp, isTrue);
  });

  test('gives memory back in the background without waiting for a frame',
      () async {
    want(['a', 'b'], full: true);
    await finishReading('a');
    await finishReading('b');
    final next = images.photo('b').value;

    final binding = TestWidgetsFlutterBinding.instance
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    binding.handleMemoryPressure();
    expect(next.fitted!.debugDisposed, isTrue);
    expect(next.full!.debugDisposed, isTrue);
    expect(images.photo('a').value.full!.debugDisposed, isFalse);
  });
}
