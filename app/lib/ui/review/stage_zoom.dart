import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The stage in whole screen pixels.
Size stagePixels(Size viewport, double pixelRatio) => Size(
      (viewport.width * pixelRatio).floorToDouble(),
      (viewport.height * pixelRatio).floorToDouble(),
    );

/// The size at which all of a photo fits a stage, both in pixels.
Size fitWithin(Size photo, Size stage) {
  final scale =
      math.min(stage.width / photo.width, stage.height / photo.height);
  return Size(
    math.max(1, (photo.width * scale).roundToDouble()),
    math.max(1, (photo.height * scale).roundToDouble()),
  );
}

/// Where a photo sits on the stage when all of it is visible.
///
/// Falls on whole screen pixels, so that a preview decoded to [fitWithin] is
/// drawn pixel for pixel and looks as sharp as the screen allows.
Rect fittedRect(Size photo, Size viewport, double pixelRatio) {
  final stage = stagePixels(viewport, pixelRatio);
  final size = fitWithin(photo, stage);
  return Rect.fromLTWH(
    ((stage.width - size.width) / 2).floorToDouble() / pixelRatio,
    ((stage.height - size.height) / 2).floorToDouble() / pixelRatio,
    size.width / pixelRatio,
    size.height / pixelRatio,
  );
}

/// Zoom and position of the photo on the stage.
///
/// The stage lays every photo out to fit, and this transformation enlarges it
/// from there. Whoever sets [value], the photo can never be pushed off the
/// stage.
class StageZoom extends TransformationController {
  Size _viewport = Size.zero;
  double _pixelRatio = 1;
  Size? _photo;
  bool _hold = false;

  /// What the person zoomed in to: the scale, the scale that was 100% then,
  /// and the point in the middle of the stage. Null while nothing is zoomed.
  ({double scale, double? full, Offset center})? _view;

  /// Whether the next photo keeps the zoom and position of this one, which is
  /// how the focus of two frames is compared.
  bool get hold => _hold;
  set hold(bool hold) {
    if (hold == _hold) return;
    _hold = hold;
    notifyListeners();
  }

  /// How much larger than fitted the photo is.
  double get scale => value.getMaxScaleOnAxis();

  /// False when the whole photo is visible. Allows for the rounding of a
  /// pinch that ends where it began.
  bool get zoomed => scale > 1.01;

  /// The zoom in percent, where 100 shows one pixel of the photo on one pixel
  /// of the screen. Null until the size of the photo is known.
  int? get percent {
    final full = _fullScale;
    return full == null ? null : (100 * scale / full).round();
  }

  /// The part of the stage that the photo covers.
  Rect get photoRect => MatrixUtils.transformRect(value, _fitted)
      .intersect(Offset.zero & _viewport);

  /// The [scale] at which the photo is at 100%.
  double? get _fullScale {
    final photo = _photo;
    if (photo == null || _viewport.isEmpty) return null;
    return photo.width / (_fitted.width * _pixelRatio);
  }

  /// Where single pixels can be told apart, whatever the size of the photo.
  double get _maxScale => math.max(4, 4 * (_fullScale ?? 1));

  Rect get _fitted {
    final photo = _photo;
    return photo == null || _viewport.isEmpty
        ? Offset.zero & _viewport
        : fittedRect(photo, _viewport, _pixelRatio);
  }

  @override
  set value(Matrix4 matrix) {
    super.value = _keepInView(matrix);
    _view = zoomed && !_viewport.isEmpty
        ? (scale: scale, full: _fullScale, center: _center)
        : null;
  }

  /// Shows the whole photo.
  void reset() => value = Matrix4.identity();

  /// Adapts to a new size of the stage.
  void resize(Size viewport, double pixelRatio) {
    if (viewport == _viewport && pixelRatio == _pixelRatio) return;
    _viewport = viewport;
    _pixelRatio = pixelRatio;
    _restoreView();
  }

  /// Tells which photo is on the stage, by its size in pixels.
  ///
  /// While zoomed in, another photo is shown at the same percentage. For the
  /// other version of the [samePhoto], RAW instead of JPG, it is the visible
  /// part that stays the same, because the two can differ in size.
  void show(Size photo, {bool samePhoto = false}) {
    if (photo == _photo) return;
    _photo = photo;
    final view = _view;
    if (samePhoto && view != null) {
      _view = (scale: view.scale, full: _fullScale, center: view.center);
    }
    _restoreView();
  }

  /// Where Space and a double-click lead: to 100% with the point under [focus]
  /// staying where it is, or back to the whole photo.
  Matrix4 toggled(Offset? focus) {
    if (zoomed) return Matrix4.identity();
    final full = _fullScale;
    // A small preview fills the stage at 100% or more already. Zooming in
    // still has to do something then.
    final target = full == null || full < 1.05 ? 2.0 : full;
    final fixed = focus ?? _viewport.center(Offset.zero);
    return _keepInView(_matrix(target, fixed * (1 - target)));
  }

  /// Applies [_view] to the photo and stage there are now. Leaves it as it is,
  /// so that it outlasts a photo too small to be shown that way.
  void _restoreView() {
    final before = value;
    super.value = _transformationOfView();
    // [photoRect] is another one even when the transformation is the same.
    if (value == before) notifyListeners();
  }

  Matrix4 _transformationOfView() {
    final view = _view;
    if (view == null) return Matrix4.identity();
    final before = view.full;
    final after = _fullScale;
    final scale = before == null || after == null
        ? view.scale
        : view.scale * after / before;
    final fitted = _fitted;
    final middle = fitted.topLeft +
        Offset(view.center.dx * fitted.width, view.center.dy * fitted.height);
    return _keepInView(
      _matrix(scale, _viewport.center(Offset.zero) - middle * scale),
    );
  }

  /// The point of the photo in the middle of the stage, as fractions of its
  /// width and height.
  Offset get _center {
    final fitted = _fitted;
    final point = toScene(_viewport.center(Offset.zero)) - fitted.topLeft;
    return Offset(point.dx / fitted.width, point.dy / fitted.height);
  }

  /// Centers the photo along a side where it is smaller than the stage, and
  /// otherwise leaves no gap between them.
  Matrix4 _keepInView(Matrix4 matrix) {
    if (_viewport.isEmpty) return matrix;
    final scale = math.min(matrix.getMaxScaleOnAxis(), _maxScale);
    if (scale <= 1) return Matrix4.identity();

    final fitted = _fitted;
    double along(double start, double from, double to, double stage) {
      if ((to - from) * scale <= stage) return (from + to) / 2 * (1 - scale);
      return start.clamp(stage - to * scale, -from * scale);
    }

    final start = matrix.getTranslation();
    var x = along(start.x, fitted.left, fitted.right, _viewport.width);
    var y = along(start.y, fitted.top, fitted.bottom, _viewport.height);

    // At exactly 100% a photo between two screen pixels would be blurred by
    // half a pixel, just when its focus is being judged.
    final full = _fullScale;
    if (full != null && (scale / full - 1).abs() < 0.001) {
      double snap(double start, double edge) =>
          ((start + edge * scale) * _pixelRatio).roundToDouble() / _pixelRatio -
          edge * scale;
      x = snap(x, fitted.left);
      y = snap(y, fitted.top);
    }
    return _matrix(scale, Offset(x, y));
  }

  static Matrix4 _matrix(double scale, Offset translation) =>
      Matrix4.diagonal3Values(scale, scale, 1)
        ..setTranslationRaw(translation.dx, translation.dy, 0);
}
