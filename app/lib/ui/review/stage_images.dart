import 'dart:async';
import 'dart:ui' as ui;
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/preview_cache.dart';
import 'stage_zoom.dart';

/// What can be shown of one photo so far.
@immutable
class StagePhoto {
  const StagePhoto({
    this.size,
    this.fitted,
    this.full,
    this.unavailable = false,
  });

  /// True size of the preview in pixels, once it has been read.
  final Size? size;

  /// Decoded to exactly the pixels it covers when all of it is visible.
  final ui.Image? fitted;

  /// Decoded in full, to look at from close by.
  final ui.Image? full;

  /// The file holds no preview that can be shown, or can't be read.
  final bool unavailable;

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
/// moving on shows them at once.
///
/// Kept out of Flutter's image cache on purpose. A single photo at full size
/// fills that cache and would push every thumbnail out of it.
class StageImages {
  StageImages(this._listen);

  final PreviewListener _listen;

  /// How many photos are read or decoded ahead at the same time. A read can't
  /// be called off, so the photo on the stage may come on top of them.
  static const _maxAhead = 2;

  final _slots = <String, _Slot>{};
  List<StageRequest> _wanted = const [];
  Size _stage = Size.zero;
  int _loads = 0;
  bool _disposed = false;

  /// The photo at [path], updated while it gets sharper.
  ValueListenable<StagePhoto> photo(String path) => _slot(path).photo;

  _Slot _slot(String path) => _slots.putIfAbsent(path, _Slot.new);

  /// Loads the [wanted] photos for a stage of [stage] pixels, the one on it
  /// first, and lets go of all others. [spare] is kept if it is there but not
  /// loaded for its own sake.
  void update(
    List<StageRequest> wanted, {
    required Size stage,
    String? spare,
  }) {
    _wanted = wanted;
    _stage = stage;
    final keep = {for (final request in wanted) request.path, ?spare};
    _slots.removeWhere((path, slot) {
      if (keep.contains(path)) return false;
      slot.release();
      return true;
    });
    // The photo on the stage may be zoomed again any moment. The others give
    // the memory back.
    for (final request in wanted.skip(1)) {
      if (!request.full) _slots[request.path]?.releaseFull();
    }
    _loadNext();
  }

  void dispose() {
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
    if (!slot.opened) return _read(request.path, slot);
    final size = slot.photo.value.size;
    if (size == null || slot.photo.value.unavailable) return;

    if (request.full &&
        slot.photo.value.full == null &&
        !slot.fullFailed &&
        (onStage || _hasRoomFor(size))) {
      unawaited(_decode(slot, null));
      return;
    }
    final fitted = fitWithin(size, _stage);
    // A small preview is enlarged by the screen. Decoding it to more pixels
    // than it has would only cost memory.
    final target = fitted.width < size.width ? fitted : size;
    if (slot.fittedSize != target) unawaited(_decode(slot, target));
  }

  void _read(String path, _Slot slot) {
    slot
      ..opened = true
      ..busy = true;
    _loads++;
    slot.subscription = _listen(path, (value) {
      // A failed read may be tried again while its error is known already.
      if (value.isLoading && !value.hasError) return;
      slot.setPreview(value.hasError ? null : value.value);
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
}

/// One photo on its way to the stage.
class _Slot {
  final photo = ValueNotifier(const StagePhoto());

  /// Whether reading has started.
  bool opened = false;

  /// Whether it is being read or decoded.
  bool busy = false;
  bool released = false;

  ProviderSubscription<Object?>? subscription;
  PreviewData? preview;

  /// The size [StagePhoto.fitted] was decoded for.
  Size? fittedSize;
  bool fullFailed = false;

  /// Takes over what was read, also when that happens once more.
  void setPreview(PreviewData? data) {
    if (released) return;
    final before = photo.value;
    preview = data;
    fittedSize = null;
    fullFailed = false;
    photo.value = data == null
        ? const StagePhoto(unavailable: true)
        : StagePhoto(
            size: Size(data.width.toDouble(), data.height.toDouble()),
          );
    _disposeAfterFrame(before.fitted);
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
        unavailable: image == null && before.full == null,
      );
      _disposeAfterFrame(before.fitted);
    }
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
    _disposeAfterFrame(photo.value.fitted);
    _disposeAfterFrame(photo.value.full);
  }

  /// Widgets may hold on to an image until they build again.
  static void _disposeAfterFrame(ui.Image? image) {
    if (image == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) => image.dispose());
  }
}
