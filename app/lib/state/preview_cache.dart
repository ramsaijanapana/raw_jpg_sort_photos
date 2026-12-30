import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants.dart';
import '../core/exif_reader.dart';
import '../core/models.dart';
import '../core/raw_preview/byte_source.dart';
import '../core/raw_preview/jpeg_scan.dart';
import '../core/raw_preview/raw_preview_extractor.dart';

// ---------------------------------------------------------------------------
// LRU cache helper (byte-budget)
// ---------------------------------------------------------------------------

/// Internal wrapper so a cached `null` (= "no preview available") is a
/// distinct, remembered value rather than an absent key.
class LruEntry<V> {
  const LruEntry(this.value);
  final V value;
}

/// A least-recently-used cache bounded by a total byte budget.
///
/// [sizeOf] reports the byte cost of a stored value; on every [put] the cache
/// evicts the oldest entries while the running total exceeds [maxBytes].
/// Storing a value whose own size exceeds [maxBytes] is tolerated: it is kept
/// (so a subsequent [get] hits) but everything else is evicted.
class LruCache<K, V> {
  LruCache(this.maxBytes, this.sizeOf);

  final int maxBytes;
  final int Function(V value) sizeOf;

  final LinkedHashMap<K, LruEntry<V>> _map = LinkedHashMap();
  final Map<K, int> _sizes = {};
  int _totalBytes = 0;

  bool containsKey(K key) => _map.containsKey(key);

  /// Returns the cached entry for [key], or null if absent. Note that a present
  /// entry may itself wrap a `null` value; check [containsKey] to distinguish.
  LruEntry<V>? get(K key) {
    final entry = _map.remove(key);
    if (entry == null) return null;
    // Re-insert to mark most-recently-used.
    _map[key] = entry;
    return entry;
  }

  void put(K key, V value) {
    // Remove any existing entry (and reclaim its bytes) first.
    if (_map.containsKey(key)) {
      _map.remove(key);
      _totalBytes -= _sizes.remove(key) ?? 0;
    }

    final size = sizeOf(value);
    _map[key] = LruEntry<V>(value);
    _sizes[key] = size;
    _totalBytes += size;

    _evictToBudget(protect: key);
  }

  void _evictToBudget({required K protect}) {
    while (_totalBytes > maxBytes && _map.length > 1) {
      final oldest = _map.keys.first;
      // Never evict the entry we just inserted, even if it alone is oversized.
      if (oldest == protect) {
        // Inserted item is the oldest only when it is the sole/over-budget
        // entry; nothing else to evict.
        if (_map.length == 1) break;
        // Move on to the next-oldest by removing and re-adding protect last.
        final entry = _map.remove(oldest)!;
        _map[oldest] = entry;
        continue;
      }
      _map.remove(oldest);
      _totalBytes -= _sizes.remove(oldest) ?? 0;
    }
  }

  int get totalBytes => _totalBytes;
  int get length => _map.length;
}

// ---------------------------------------------------------------------------
// What the UI asks for
// ---------------------------------------------------------------------------

/// Which file of a RAW+JPG pair to look at.
enum PhotoSource { jpg, raw }

/// The file to show for [photo], falling back to the one it has.
String previewPathFor(PhotoPair photo, PhotoSource source) {
  final file = switch (source) {
    PhotoSource.jpg => photo.jpg ?? photo.raw!,
    PhotoSource.raw => photo.raw ?? photo.jpg!,
  };
  return file.path;
}

/// An encoded preview and its true pixel size, as displayed (that is, after
/// any EXIF rotation).
class PreviewData {
  const PreviewData({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}

/// Loads previews and remembers recent ones within a byte budget.
class PreviewRepository {
  PreviewRepository({this.onClear});

  /// Called by [clear], for whoever still shows what was loaded before.
  final VoidCallback? onClear;

  static final int _budget = switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => 96 * 1024 * 1024,
    _ => 256 * 1024 * 1024,
  };

  var _cache = _emptyCache();
  var _running = <String, Future<PreviewData?>>{};

  static LruCache<String, PreviewData?> _emptyCache() =>
      LruCache(_budget, (data) => data?.bytes.lengthInBytes ?? 16);

  /// The remembered preview for [path], or null when it has to be loaded.
  LruEntry<PreviewData?>? peek(String path) => _cache.get(path);

  /// The preview for the RAW or JPG file at [path], or null when it holds none
  /// that can be shown.
  ///
  /// Throws a [FileSystemException] when the file cannot be read. That is not
  /// remembered: the drive may be back the next time.
  Future<PreviewData?> load(String path) {
    final known = peek(path);
    if (known != null) return Future.value(known.value);
    return _running[path] ??= _load(path);
  }

  Future<PreviewData?> _load(String path) async {
    // Held on to, so that a load that [clear] overtakes leaves nothing behind
    // in the new ones.
    final (cache, running) = (_cache, _running);
    try {
      final data = await _read(path);
      cache.put(path, data);
      return data;
    } finally {
      running.remove(path);
    }
  }

  static Future<PreviewData?> _read(String path) async {
    final file = File(path);
    final bytes = isRaw(path) ? await extractPreview(file) : await _all(file);
    if (bytes == null) return null;

    final header = JpegHeader.read(
      MemorySource(bytes),
      (offset: 0, length: bytes.length),
    );
    if (header != null) {
      return PreviewData(
        bytes: withEnd(bytes),
        width: header.displayWidth,
        height: header.displayHeight,
      );
    }

    // Not a JPEG, whatever its name says. It may still be a picture.
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final data = PreviewData(
        bytes: bytes,
        width: descriptor.width,
        height: descriptor.height,
      );
      descriptor.dispose();
      return data;
    } catch (_) {
      return null;
    } finally {
      buffer.dispose();
    }
  }

  /// The contents of [file], read in one go. [File.readAsBytes] fetches and
  /// copies one small piece after another, which takes three times as long for
  /// the size of a photo.
  static Future<Uint8List> _all(File file) async {
    final open = await file.open();
    try {
      final length = await open.length();
      final bytes = await open.read(length);
      if (bytes.length == length) return bytes;
      throw FileSystemException('Only part of the file was read', file.path);
    } finally {
      await open.close();
    }
  }

  /// Gives back the memory that the remembered previews take up. They are read
  /// again when they are needed.
  void releaseMemory() => _cache = _emptyCache();

  /// Forgets everything. Called when another folder is opened, because a
  /// different card can hold different photos under the very same paths.
  void clear() {
    _cache = _emptyCache();
    _running = {};
    _thumbnails = _LoadQueue(_maxThumbnails);
    _exposures = _LoadQueue(_maxExposures);
    try {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    } on FlutterError {
      // Without an app around it, as in a unit test, there is no image cache.
    }
    onClear?.call();
  }
}

final Provider<PreviewRepository> previewRepositoryProvider = Provider(
  (ref) => PreviewRepository(
    onClear: () => ref
      ..invalidate(previewProvider, asReload: true)
      ..invalidate(exifProvider, asReload: true),
  ),
);

/// The preview for the RAW or JPG file at a path (see [previewPathFor]).
/// Null when the file holds no usable preview.
///
/// A preview that was loaded before is there at once, without a moment of
/// loading in between. A file that cannot be read is an error right away.
final previewProvider = FutureProvider.autoDispose.family<PreviewData?, String>(
  (ref, path) {
    final repository = ref.read(previewRepositoryProvider);
    final known = repository.peek(path);
    return known == null ? repository.load(path) : known.value;
  },
  retry: (_, _) => null,
);

/// Exposure details for the RAW or JPG file at a path. Pass
/// [PhotoPair.primary]'s path. Null when there are none.
///
/// Only two are read at a time, the most recently requested first, and only
/// while somebody waits for them.
final exifProvider = FutureProvider.autoDispose.family<ExifSummary?, String>(
  (ref, path) {
    final exposure = _Exposure(ref, path);
    _exposures.add(exposure);
    // Its turn may have passed while nobody was waiting.
    ref.onResume(() => _exposures.add(exposure));
    return exposure.summary;
  },
);

/// Reads the exposure of one photo, once its turn has come.
class _Exposure implements _Load {
  _Exposure(this._ref, this._path);

  final Ref _ref;
  final String _path;
  final _summary = Completer<ExifSummary?>();
  bool _started = false;

  Future<ExifSummary?> get summary => _summary.future;

  @override
  bool get isWanted => !_started && _ref.mounted && !_ref.isPaused;

  @override
  Future<void> load() {
    _started = true;
    _summary.complete(readExif(File(_path)));
    return summary;
  }
}

/// A filmstrip or contact sheet thumbnail: `Image(image: PhotoThumbnail(p))`.
///
/// Decodes to at most [extent] pixels on the longer side, keeping the photo's
/// shape and rotation. Retention is left to Flutter's image cache. Reports an
/// error when no thumbnail can be made, so always give `Image` an
/// `errorBuilder`.
///
/// Only a few load at a time, the most recently requested first, and only
/// while a widget shows them.
@immutable
class PhotoThumbnail extends ImageProvider<PhotoThumbnail> {
  PhotoThumbnail(PhotoPair photo, {this.extent = 256})
      : rawPath = photo.raw?.path,
        jpgPath = photo.jpg?.path,
        _queue = _thumbnails;

  final String? rawPath;
  final String? jpgPath;
  final int extent;

  /// Changes with [PreviewRepository.clear], which makes this a different
  /// thumbnail even when the paths are the same.
  final _LoadQueue _queue;

  @override
  Future<PhotoThumbnail> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    PhotoThumbnail key,
    ImageDecoderCallback decode,
  ) =>
      _ThumbnailCompleter(key, decode);

  Future<ui.Image> _load(ImageDecoderCallback decode) async {
    final (raw, jpg) = (rawPath, jpgPath);
    // A JPG straight from the camera is a lot to read and to decode for a
    // thumbnail, so all of it is the last thing to try.
    for (final (path, extract) in [
      if (raw != null) (raw, extractThumbnail),
      if (jpg != null) (jpg, extractJpgThumbnail),
    ]) {
      try {
        final small = await extract(File(path), minSize: extent);
        if (small == null) continue;
        final buffer = await ui.ImmutableBuffer.fromUint8List(small);
        return await _decode(buffer, decode);
      } catch (_) {
        if (jpg == null) rethrow;
      }
    }
    if (jpg == null) throw StateError('No thumbnail in $raw');
    try {
      return await _decode(await ui.ImmutableBuffer.fromFilePath(jpg), decode);
    } catch (_) {
      // Its end may be missing, which is no reason to show nothing.
      final bytes = withEnd(await PreviewRepository._all(File(jpg)));
      return _decode(await ui.ImmutableBuffer.fromUint8List(bytes), decode);
    }
  }

  Future<ui.Image> _decode(
    ui.ImmutableBuffer buffer,
    ImageDecoderCallback decode,
  ) async {
    final codec = await decode(
      buffer,
      getTargetSize: (width, height) => width >= height
          ? ui.TargetImageSize(width: extent < width ? extent : width)
          : ui.TargetImageSize(height: extent < height ? extent : height),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoThumbnail &&
      other.rawPath == rawPath &&
      other.jpgPath == jpgPath &&
      other.extent == extent &&
      other._queue == _queue;

  @override
  int get hashCode => Object.hash(rawPath, jpgPath, extent);
}

/// Hands one thumbnail to the widgets that show it, once its turn has come.
class _ThumbnailCompleter extends ImageStreamCompleter implements _Load {
  _ThumbnailCompleter(this._thumbnail, this._decode) {
    // A photo without a thumbnail is nothing to alert a developer to. Without
    // this it would be, when nobody looks at it any more.
    addEphemeralErrorListener((_, _) {});
  }

  final PhotoThumbnail _thumbnail;
  final ImageDecoderCallback _decode;

  /// The image cache is the first to listen and stays until the image is
  /// there. All others are widgets that show the thumbnail.
  ImageStreamListener? _cache;
  int _viewers = 0;
  bool _started = false;
  bool _disposed = false;

  @override
  bool get isWanted => !_started && _viewers > 0;

  @override
  void addListener(ImageStreamListener listener) {
    super.addListener(listener);
    if (_cache == null) {
      _cache = listener;
      return;
    }
    _viewers++;
    if (isWanted) _thumbnail._queue.add(this);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    if (listener != _cache) _viewers--;
    super.removeListener(listener);
  }

  @override
  void onDisposed() {
    _disposed = true;
    super.onDisposed();
  }

  @override
  Future<void> load() async {
    _started = true;
    try {
      final image = await _thumbnail._load(_decode);
      if (_disposed) {
        image.dispose();
      } else {
        setImage(ImageInfo(image: image));
      }
    } catch (error, stack) {
      if (_disposed) return;
      reportError(
        context: ErrorDescription('while loading a thumbnail'),
        exception: error,
        stack: stack,
        silent: true,
      );
      // That a file has no thumbnail stays true. Anything else, such as a card
      // that was pulled out, may be over the next time, so the image cache
      // must not remember it.
      if (error is! StateError) {
        PaintingBinding.instance.imageCache.evict(_thumbnail);
      }
    }
  }
}

/// What waits for its turn in a [_LoadQueue].
abstract interface class _Load {
  /// Whether it is still to be loaded and somebody is waiting for it.
  bool get isWanted;

  Future<void> load();
}

/// Decides what loads next.
///
/// Racing through thousands of photos asks for far more than can be loaded in
/// that time. What was asked for last is what is on screen now, so it goes
/// first, and what has left the screen is not loaded at all.
class _LoadQueue {
  _LoadQueue(this._maxLoads);

  final int _maxLoads;

  /// The next one first.
  final _waiting = <_Load>[];

  /// Asked for just now, in the order in which they are on screen.
  final _arrived = <_Load>[];
  int _loads = 0;

  void add(_Load load) {
    if (_arrived.isEmpty) scheduleMicrotask(_admit);
    _arrived.add(load);
  }

  void _admit() {
    _waiting.insertAll(0, _arrived);
    _arrived.clear();
    _loadNext();
  }

  void _loadNext() {
    while (_loads < _maxLoads && _waiting.isNotEmpty) {
      final next = _waiting.removeAt(0);
      if (!next.isWanted) continue;
      _loads++;
      // What goes wrong is a matter for those who wait for it.
      next.load().whenComplete(() {
        _loads--;
        _loadNext();
      }).ignore();
    }
  }
}

/// With more, the large photo beside a filmstrip takes longer to appear,
/// because both need the same processor cores. The filmstrip gains little.
const _maxThumbnails = 4;

/// Every read waits for the drive in an isolate of its own. When too many of
/// them wait, the window stops responding.
const _maxExposures = 2;

var _thumbnails = _LoadQueue(_maxThumbnails);
var _exposures = _LoadQueue(_maxExposures);
