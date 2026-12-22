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
  final _lru = LruCache<String, PreviewData?>(
    96 * 1024 * 1024,
    (data) => data?.bytes.lengthInBytes ?? 16,
  );

  Future<PreviewData?> load(String path) async {
    if (_lru.containsKey(path)) return _lru.get(path)!.value;
    final file = File(path);
    final bytes =
        isRaw(path) ? await extractPreview(file) : await file.readAsBytes();
    PreviewData? data;
    if (bytes != null) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      data = PreviewData(
        bytes: bytes,
        width: descriptor.width,
        height: descriptor.height,
      );
      descriptor.dispose();
      buffer.dispose();
    }
    _lru.put(path, data);
    return data;
  }

  /// Forgets everything. Called when another folder is opened, because a
  /// different card can hold different photos under the very same paths.
  void clear() {}
}

final previewRepositoryProvider =
    Provider<PreviewRepository>((_) => PreviewRepository());

/// The preview for the RAW or JPG file at a path (see [previewPathFor]).
/// Null when the file holds no usable preview.
final previewProvider = FutureProvider.autoDispose.family<PreviewData?, String>(
  (ref, path) => ref.read(previewRepositoryProvider).load(path),
);

/// Exposure details for the RAW or JPG file at a path. Pass
/// [PhotoPair.primary]'s path. Null when there are none.
final exifProvider = FutureProvider.autoDispose.family<ExifSummary?, String>(
  (ref, path) => readExif(File(path)),
);

/// A filmstrip or contact sheet thumbnail: `Image(image: PhotoThumbnail(p))`.
///
/// Decodes to at most [extent] pixels on the longer side, keeping the photo's
/// shape and rotation. Retention is left to Flutter's image cache. Reports an
/// error when no thumbnail can be made, so always give `Image` an
/// `errorBuilder`.
@immutable
class PhotoThumbnail extends ImageProvider<PhotoThumbnail> {
  PhotoThumbnail(PhotoPair photo, {this.extent = 256})
      : rawPath = photo.raw?.path,
        jpgPath = photo.jpg?.path;

  final String? rawPath;
  final String? jpgPath;
  final int extent;

  @override
  Future<PhotoThumbnail> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    PhotoThumbnail key,
    ImageDecoderCallback decode,
  ) =>
      MultiFrameImageStreamCompleter(
        codec: _load(decode),
        scale: 1,
        debugLabel: rawPath ?? jpgPath,
      );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    Uint8List? bytes;
    if (rawPath != null) bytes = await extractThumbnail(File(rawPath!));
    if (bytes == null && jpgPath != null) {
      bytes = await File(jpgPath!).readAsBytes();
    }
    if (bytes == null) throw StateError('No thumbnail in $rawPath');
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(
      buffer,
      getTargetSize: (width, height) => width >= height
          ? ui.TargetImageSize(width: extent < width ? extent : width)
          : ui.TargetImageSize(height: extent < height ? extent : height),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoThumbnail &&
      other.rawPath == rawPath &&
      other.jpgPath == jpgPath &&
      other.extent == extent;

  @override
  int get hashCode => Object.hash(rawPath, jpgPath, extent);
}
