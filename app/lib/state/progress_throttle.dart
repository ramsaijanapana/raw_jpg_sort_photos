import '../core/models.dart';

/// Passes on progress updates at a rate a screen can show.
///
/// Moving files within a drive can finish thousands a second; rebuilding the
/// screen for each one would make the work slower than the files do.
class ProgressThrottle {
  ProgressThrottle(
    this._emit, {
    this.interval = const Duration(milliseconds: 50),
  });

  final void Function(SortProgress) _emit;
  final Duration interval;
  final Stopwatch _sinceLast = Stopwatch();

  void add(SortProgress progress) {
    // Always show the first and the last file.
    if (_sinceLast.isRunning &&
        _sinceLast.elapsed < interval &&
        progress.current < progress.total) {
      return;
    }
    _sinceLast
      ..reset()
      ..start();
    _emit(progress);
  }
}
