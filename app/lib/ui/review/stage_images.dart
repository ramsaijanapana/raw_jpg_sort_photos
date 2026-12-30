import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/preview_cache.dart';
import 'stage_zoom.dart';

/// Why nothing can be shown of a photo.
enum PhotoProblem {
  /// The file holds no preview that can be shown.
  noPreview,

  /// The file can’t be read. It may be possible the next time.
  unreadable,
}

/// What can be shown of one photo so far.
@immutable
class StagePhoto {
  const StagePhoto({this.size, this.fitted, this.full, this.problem});

  /// True size of the preview in pixels, once it has been read.
  final Size? size;

  /// Decoded to exactly the pixels it covers when all of it is visible.
  final ui.Image? fitted;

  /// Decoded in full, to look at from close by.
  final ui.Image? full;

  /// Null unless there is nothing to show.
  final PhotoProblem? problem;

  bool get unavailable => problem != null;
  bool get sharp => fitted != null || full != null;
}

/// A photo the stage needs now or is likely to need next.
class StageRequest {
  const StageRequest(this.path, {this.full = false});

  /// See [previewPathFor].
  final String path;

  /// Whether it is, or will be, looked at from close by.
  final bool full;
}

/// Starts loading the preview at a path and reports how that goes.
typedef PreviewListener = ProviderSubscription<AsyncValue<PreviewData?>>
    Function(String path, void Function(AsyncValue<PreviewData?>) onChange);

/// Decodes the photo on the stage, then the ones likely to come next, so that
/// moving on shows them at once. Photos that were on it a moment ago stay
/// decoded, because comparing them means going back and forth.
///
/// Kept out of Flutter's image cache on purpose. A single photo at full size
/// fills that cache and would push every thumbnail out of it.
class StageImages with WidgetsBindingObserver {
  StageImages(this._listen, {int? seenBudget})
      : _seenBudget = seenBudget ?? _defaultSeenBudget {
    WidgetsBinding.instance.addObserver(this);
  }

  final PreviewListener _listen;

  /// How many bytes the photos seen before may take up.
  final int _seenBudget;

  /// How many photos are read or decoded ahead at the same time. A read can't
  /// be called off, so the photo on the stage may come on top of them.
  static const _maxAhead = 2;

  /// The photos needed longest ago come first.
  final _slots = <String, _Slot>{};
  List<StageRequest> _wanted = const [];
  Size _stage = Size.zero;
  int _loads = 0;
  bool _disposed = false;

  /// The photo at [path], updated while it gets sharper.
  ValueListenable<StagePhoto> photo(String path) => _slot(path).photo;

  _Slot _slot(String path) => _slots.putIfAbsent(path, _Slot.new);

  /// Loads the [wanted] photos for a stage of [stage] pixels, the one on it
  /// first, and sets all others aside. [spare] is kept if it is there but not
  /// loaded for its own sake.
  void update(
    List<StageRequest> wanted, {
    required Size stage,
    String? spare,
  }) {
    _wanted = wanted;
    _stage = stage;
    _setAside({for (final request in wanted) request.path, ?spare});
    // The photo on the stage may be zoomed again any moment. The others give
    // the memory back.
    for (final request in wanted.skip(1)) {
      if (!request.full) _slots[request.path]?.releaseFull();
    }
    _loadNext();
  }

  /// Sets all photos aside while nobody can see the stage.
  void rest() => update(const [], stage: _stage);

  /// Gives back all that is not on the screen. The next [update] loads again
  /// what is needed by then.
  @override
  void didHaveMemoryPressure() {
    final shown = _wanted.firstOrNull;
    _wanted = [?shown];
    for (final path in _slots.keys.toList()) {
      if (path != shown?.path) _slots.remove(path)!.release();
    }
    final slot = _slots[shown?.path];
    if (slot != null && slot.photo.value.fitted != null && !shown!.full) {
      slot.releaseFull();
    }
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Reduces all photos but the [needed] ones to what it takes to show them
  /// again at once, and lets go of the oldest when they still take up too much.
  void _setAside(Set<String> needed) {
    for (final path in needed) {
      final slot = _slots.remove(path);
      if (slot != null) _slots[path] = slot;
    }
    var bytes = 0;
    for (final path in _slots.keys.toList().reversed) {
      if (needed.contains(path)) continue;
      final slot = _slots[path]!;
      final fitted = slot.photo.value.fitted;
      if (fitted != null) bytes += fitted.width * fitted.height * 4;
      if (fitted == null || slot.busy || bytes > _seenBudget) {
        slot.release();
        _slots.remove(path);
      } else {
        slot.setAside();
      }
    }
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    for (final slot in _slots.values) {
      slot.release();
    }
    _slots.clear();
  }

  void _loadNext() {
    if (_disposed || _stage.isEmpty) return;
    for (final (i, request) in _wanted.indexed) {
      if (_loads >= (i == 0 ? _maxAhead + 1 : _maxAhead)) return;
      final slot = _slot(request.path);
      if (!slot.busy) _advance(request, slot, onStage: i == 0);
      // Nothing may compete with the photo that is being looked at.
      if (i == 0 && slot.busy) return;
    }
  }

  /// Takes the next step towards showing the photo of [request], if any.
  void _advance(StageRequest request, _Slot slot, {required bool onStage}) {
    final StagePhoto(:size, :full, :unavailable) = slot.photo.value;
    if (unavailable) return;
    if (size == null) return _read(request.path, slot);

    final closeUp = request.full &&
        full == null &&
        !slot.fullFailed &&
        (onStage || _hasRoomFor(size));
    final fitted = fitWithin(size, _stage);
    // A small preview is enlarged by the screen. Decoding it to more pixels
    // than it has would only cost memory.
    final target = fitted.width < size.width ? fitted : size;
    if (!closeUp && slot.fittedSize == target) return;

    // A photo that was set aside is as sharp as before. Its file is needed
    // again only for another size.
    if (slot.preview == null) return _read(request.path, slot);
    unawaited(_decode(slot, closeUp ? null : target));
  }

  void _read(String path, _Slot slot) {
    slot.busy = true;
    _loads++;
    slot.subscription = _listen(path, (value) {
      // A failed read may be tried again while its error is known already.
      if (value.isLoading && !value.hasError) return;
      slot.setPreview(
        value.hasError ? null : value.value,
        problem: value.hasError
            ? PhotoProblem.unreadable
            : PhotoProblem.noPreview,
      );
      _finish(slot);
    });
  }

  /// Decodes a photo to [target] pixels, or in full.
  Future<void> _decode(_Slot slot, Size? target) async {
    slot.busy = true;
    _loads++;
    ui.Image? image;
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(slot.preview!.bytes),
        getTargetSize: target == null
            ? null
            : (_, _) => ui.TargetImageSize(
                  width: target.width.toInt(),
                  height: target.height.toInt(),
                ),
      );
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    } catch (_) {
      // Whatever is wrong with the file, there is nothing to show.
    }
    slot.setImage(image, target);
    _finish(slot);
  }

  void _finish(_Slot slot) {
    if (slot.busy) {
      slot.busy = false;
      _loads--;
    }
    if (slot.released) slot.subscription?.close();
    _loadNext();
  }

  /// Whether one more photo can be held at full size ahead of time.
  bool _hasRoomFor(Size size) {
    var pixels = size.width * size.height;
    for (final slot in _slots.values) {
      final full = slot.photo.value.full;
      if (full != null) pixels += full.width * full.height;
    }
    return pixels * 4 <= _fullSizeBudget;
  }

  static final int _fullSizeBudget = switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => 200 * 1024 * 1024,
    _ => 800 * 1024 * 1024,
  };

  /// Room for about 70 photos in a window of 1720 x 1000 pixels, and for 10 on
  /// a whole 4K screen or on a phone.
  static final int _defaultSeenBudget = switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => 48 * 1024 * 1024,
    _ => 256 * 1024 * 1024,
  };
}

/// One photo on its way to the stage.
class _Slot {
  final photo = ValueNotifier(const StagePhoto());

  /// Whether it is being read or decoded.
  bool busy = false;
  bool released = false;

  ProviderSubscription<Object?>? subscription;
  PreviewData? preview;

  /// The size [StagePhoto.fitted] was decoded for.
  Size? fittedSize;
  bool fullFailed = false;

  /// Takes over what was read, also when that happens once more. The photo
  /// then stays in sight until it has been decoded again. Without [data] it
  /// has the [problem].
  void setPreview(PreviewData? data, {required PhotoProblem problem}) {
    if (released) return;
    final before = photo.value;
    preview = data;
    fittedSize = null;
    fullFailed = false;
    final size = data == null
        ? null
        : Size(data.width.toDouble(), data.height.toDouble());
    final fitted = size == before.size ? before.fitted : null;
    photo.value = StagePhoto(
      size: size,
      fitted: fitted,
      problem: data == null ? problem : null,
    );
    if (fitted == null) _disposeAfterFrame(before.fitted);
    _disposeAfterFrame(before.full);
  }

  /// Takes over a photo decoded to [target], or in full. Null when that
  /// failed.
  void setImage(ui.Image? image, Size? target) {
    if (released) {
      image?.dispose();
      return;
    }
    final before = photo.value;
    if (target == null) {
      fullFailed = image == null;
      photo.value =
          StagePhoto(size: before.size, fitted: before.fitted, full: image);
    } else {
      fittedSize = target;
      photo.value = StagePhoto(
        size: before.size,
        fitted: image,
        full: before.full,
        problem: image == null && before.full == null
            ? PhotoProblem.noPreview
            : null,
      );
      _disposeAfterFrame(before.fitted);
    }
  }

  /// Gives back everything but the photo as it was last fitted to the stage.
  void setAside() {
    releaseFull();
    subscription?.close();
    subscription = null;
    preview = null;
  }

  void releaseFull() {
    final before = photo.value;
    if (before.full == null) return;
    photo.value = StagePhoto(size: before.size, fitted: before.fitted);
    _disposeAfterFrame(before.full);
  }

  void release() {
    released = true;
    // A read in progress is seen through, so that it counts as one of the
    // loads until it really is over.
    if (!busy) subscription?.close();
    final StagePhoto(:fitted, :full) = photo.value;
    photo.value = const StagePhoto();
    _disposeAfterFrame(fitted);
    _disposeAfterFrame(full);
  }

  /// Widgets may hold on to an image until they build again. In the background
  /// that can take hours, and there the memory is needed most.
  static void _disposeAfterFrame(ui.Image? image) {
    if (image == null) return;
    if (!WidgetsBinding.instance.framesEnabled) return image.dispose();
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
  }
}
