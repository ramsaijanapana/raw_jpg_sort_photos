import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/ui/review/stage_zoom.dart';

void main() {
  const viewport = Size(1000, 500);
  const photo = Size(3000, 2000);

  StageZoom zoomOn(Size photo, {double pixelRatio = 1}) {
    final zoom = StageZoom()
      ..resize(viewport, pixelRatio)
      ..show(photo);
    addTearDown(zoom.dispose);
    return zoom;
  }

  /// The point of the photo under [onStage], as fractions of its sides.
  Offset photoPoint(StageZoom zoom, Size photo, Offset onStage) {
    final fitted = fittedRect(photo, viewport, 1);
    final point = zoom.toScene(onStage) - fitted.topLeft;
    return Offset(point.dx / fitted.width, point.dy / fitted.height);
  }

  test('a fitted photo covers whole screen pixels', () {
    expect(fittedRect(photo, viewport, 1),
        const Rect.fromLTWH(125, 0, 750, 500));
    // 501 screen pixels high, so the photo is 751.5 wide before rounding.
    expect(
      fittedRect(photo, const Size(500, 250.5), 2),
      const Rect.fromLTWH(62, 0, 376, 250.5),
    );
  });

  test('zooms to one photo pixel on one screen pixel', () {
    for (final pixelRatio in [1.0, 2.0]) {
      final zoom = zoomOn(photo, pixelRatio: pixelRatio);
      expect(zoom.percent, 25 * pixelRatio);

      zoom.value = zoom.toggled(null);
      expect(zoom.percent, 100);
      expect(zoom.scale, moreOrLessEquals(4 / pixelRatio));

      zoom.value = zoom.toggled(null);
      expect(zoom.zoomed, isFalse);
    }
  });

  test('the point under the pointer stays where it is', () {
    final zoom = zoomOn(photo);
    const pointer = Offset(300, 200);
    final before = photoPoint(zoom, photo, pointer);
    zoom.value = zoom.toggled(pointer);
    final after = photoPoint(zoom, photo, pointer);
    expect(after.dx, moreOrLessEquals(before.dx, epsilon: 0.001));
    expect(after.dy, moreOrLessEquals(before.dy, epsilon: 0.001));
  });

  test('zooming in always does something, even on a small preview', () {
    final zoom = zoomOn(const Size(600, 400));
    zoom.value = zoom.toggled(null);
    expect(zoom.scale, 2);
  });

  test('the photo cannot be pushed off the stage', () {
    final zoom = zoomOn(photo);
    zoom.value = zoom.toggled(null);
    zoom.value = zoom.value.clone()..translateByDouble(5000, 5000, 0, 1);
    expect(zoom.photoRect, Offset.zero & viewport);

    // Barely zoomed, it is still narrower than the stage and stays centered.
    zoom.value = Matrix4.diagonal3Values(1.2, 1.2, 1)
      ..setTranslationRaw(-300, 0, 0);
    expect(zoom.photoRect.center.dx, viewport.width / 2);
    expect(zoom.photoRect.width, 900);
  });

  group('from one photo to the next', () {
    test('shows the same percentage and the same spot', () {
      final zoom = zoomOn(photo);
      zoom.value = zoom.toggled(const Offset(700, 100));
      final center = photoPoint(zoom, photo, viewport.center(Offset.zero));

      const next = Size(2916, 1944);
      zoom.show(next);
      expect(zoom.percent, 100);
      final after = photoPoint(zoom, next, viewport.center(Offset.zero));
      expect(after.dx, moreOrLessEquals(center.dx, epsilon: 0.001));
      expect(after.dy, moreOrLessEquals(center.dy, epsilon: 0.001));
    });

    test('shows the same part for the RAW and the JPG of one photo', () {
      final zoom = zoomOn(photo);
      zoom.value = zoom.toggled(null);
      zoom.show(const Size(1500, 1000), samePhoto: true);
      expect(zoom.scale, moreOrLessEquals(4));
      expect(zoom.percent, 200);
    });

    test('remembers the zoom across a photo too small for it', () {
      final zoom = zoomOn(photo);
      zoom.value = zoom.toggled(null);
      zoom.show(const Size(160, 120));
      expect(zoom.zoomed, isFalse);
      zoom.show(photo);
      expect(zoom.percent, 100);
    });
  });

  test('tells when the photo takes another place without being zoomed', () {
    final zoom = zoomOn(photo);
    var places = <Rect>[];
    zoom.addListener(() => places.add(zoom.photoRect));

    zoom.show(const Size(2000, 3000));
    expect(places.single.size.aspectRatio, closeTo(2 / 3, 0.01));
    places = [];
    zoom.resize(const Size(400, 600), 1);
    expect(places.single, const Rect.fromLTWH(0, 0, 400, 600));

    places = [];
    zoom
      ..show(const Size(2000, 3000))
      ..resize(const Size(400, 600), 1);
    expect(places, isEmpty, reason: 'nothing has changed');
  });

  test('keeps the percentage and the spot when the window changes', () {
    final zoom = zoomOn(photo);
    zoom.value = zoom.toggled(null);
    zoom.resize(const Size(800, 600), 1);
    expect(zoom.percent, 100);
    zoom
      ..reset()
      ..resize(const Size(1200, 700), 1);
    expect(zoom.zoomed, isFalse);
  });
}
