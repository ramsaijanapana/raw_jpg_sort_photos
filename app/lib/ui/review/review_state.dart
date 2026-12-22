import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../services/prefs_service.dart';
import '../../state/cull_controller.dart';

/// [CullState.visible] for widgets to watch: it changes only when the photos
/// that pass the filter may have changed, not with every step through them.
final visiblePhotosProvider = Provider<List<int>>((ref) {
  ref.watch(
    cullControllerProvider.select(
      (s) => (s.pairs, s.filter, s.filter == CullFilter.all ? null : s.flags),
    ),
  );
  return ref.read(cullControllerProvider).visible;
});

/// Whether the exposure is shown under the photo. Remembered between runs.
class ShowExposure extends Notifier<bool> {
  @override
  bool build() => ref.read(prefsServiceProvider).showExif;

  void toggle() {
    state = !state;
    unawaited(ref.read(prefsServiceProvider).setShowExif(state));
  }
}

final showExposureProvider =
    NotifierProvider<ShowExposure, bool>(ShowExposure.new);

/// The photos worth having ready: the next two, the previous one, and the one
/// that a decision leads to.
List<PhotoPair> likelyNext(CullState state) {
  final next = state.nextVisible(state.index);
  int? undecided;
  if (state.filter == CullFilter.all) {
    for (var i = state.index + 1; i < state.pairs.length; i++) {
      if (state.flagOf(state.pairs[i]) != CullFlag.undecided) continue;
      undecided = i;
      break;
    }
  }
  final indexes = {
    ?next,
    ?undecided,
    ?state.nextVisible(state.index, forward: false),
    if (next != null) ?state.nextVisible(next),
  };
  return [for (final i in indexes) state.pairs[i]];
}
