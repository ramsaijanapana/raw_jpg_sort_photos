import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/progress_throttle.dart';

void main() {
  /// Which of [total] files are shown when they all come at once.
  List<int> shownOf(int total, Duration interval) {
    final shown = <int>[];
    final throttle =
        ProgressThrottle((p) => shown.add(p.current), interval: interval);
    for (var i = 1; i <= total; i++) {
      throttle.add(SortProgress(current: i, total: total, fileName: 'IMG_$i'));
    }
    return shown;
  }

  test('shows the first and the last file, whatever happens between', () {
    expect(shownOf(1000, const Duration(hours: 1)), [1, 1000]);
    expect(shownOf(1, const Duration(hours: 1)), [1]);
  });

  test('shows every file that takes its time', () {
    expect(shownOf(4, Duration.zero), [1, 2, 3, 4]);
  });
}
