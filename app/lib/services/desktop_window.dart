import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import 'prefs_service.dart';

const _firstSize = Size(1100, 760);
const _smallestSize = Size(720, 600);

/// The smallest size the window can be given on [screen].
Size smallestWindow(Rect screen) => Size(
      min(_smallestSize.width, screen.width),
      min(_smallestSize.height, screen.height),
    );

/// Where the window opens on [screen], which is the part of a screen that no
/// taskbar covers. [last] is where the person left it.
///
/// All of the window is on the screen afterwards, whatever has happened since:
/// the monitor it was on may be gone or have become smaller.
Rect openingFrame(Rect screen, {Rect? last}) {
  final wanted = last?.size ?? _firstSize;
  final smallest = smallestWindow(screen);
  final size = Size(
    wanted.width.clamp(smallest.width, screen.width),
    wanted.height.clamp(smallest.height, screen.height),
  );
  if (last == null || !screen.contains(last.center)) {
    return Alignment.center.inscribe(size, screen);
  }
  return Offset(
        last.left.clamp(screen.left, screen.right - size.width),
        last.top.clamp(screen.top, screen.bottom - size.height),
      ) &
      size;
}

/// Opens the window on Windows and Linux the way the person left it, and keeps
/// track of that from then on. On macOS the system does both, see
/// MainFlutterWindow.swift.
class DesktopWindow with WindowListener {
  DesktopWindow(this._prefs);

  final PrefsService _prefs;
  Timer? _settled;

  /// Has to run before the first frame, which is when the window appears.
  Future<void> open() async {
    final screen = await _screen();
    final frame = openingFrame(screen, last: _prefs.windowFrame);
    await windowManager.setMinimumSize(smallestWindow(screen));
    if (Platform.isLinux) {
      // The window manager decides where windows go.
      await windowManager.setSize(frame.size);
      await _showEmpty();
    } else {
      await windowManager.setBounds(frame);
      if (_prefs.windowMaximized) {
        // Only once the window is on the screen. Before that, Windows would
        // show it at its normal size after all.
        unawaited(
          WidgetsBinding.instance.waitUntilFirstFrameRasterized
              .then((_) => windowManager.maximize()),
        );
      }
    }
    windowManager.addListener(this);
  }

  /// Shows the window while there is nothing in it yet, and waits until the
  /// window manager is done with its size.
  ///
  /// On Linux, the first picture that Flutter draws has to fit the window. If
  /// the window grows after it, Flutter waits a tenth of a second for the next
  /// picture and then reads on behind the end of the one it has. On a busy
  /// computer that crashed the app, when its window had been left larger than
  /// the runner makes it, or maximized.
  Future<void> _showEmpty() async {
    await windowManager.show();
    final maximized = _prefs.windowMaximized;
    // Only now that it is on the screen. Before that, Linux would forget the
    // size it goes back to.
    if (maximized) await windowManager.maximize();

    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    var size = view.physicalSize;
    // Half a second at most: a window manager may do something else instead.
    for (var i = 0, unchanged = 0; i < 50 && unchanged < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final done = view.physicalSize == size &&
          (!maximized || await windowManager.isMaximized());
      unchanged = done ? unchanged + 1 : 0;
      size = view.physicalSize;
    }
  }

  /// The free part of the screen to open on.
  Future<Rect> _screen() async {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final scales = {
      for (final display in view.platformDispatcher.displays)
        display.devicePixelRatio,
    };
    if (Platform.isWindows && scales.length > 1) {
      // Screens of different scales have no coordinates in common, and
      // window_manager reads all of them in the scale of the main screen, where
      // the window was created. So it stays there. How much of that screen is
      // free is not known: leave room for a taskbar on any side.
      return (Offset.zero & view.display.size / view.display.devicePixelRatio)
          .deflate(48);
    }
    // The screen with the pointer on it.
    return Rect.fromPoints(
      await calcWindowPosition(Size.zero, Alignment.topLeft),
      await calcWindowPosition(Size.zero, Alignment.bottomRight),
    );
  }

  /// Every kind of change ends up here, many times over while a window is
  /// being dragged.
  @override
  void onWindowEvent(String eventName) {
    _settled?.cancel();
    _settled = Timer(const Duration(milliseconds: 500), _remember);
  }

  Future<void> _remember() async {
    if (await windowManager.isMinimized() ||
        await windowManager.isFullScreen()) {
      return;
    }
    final maximized = await windowManager.isMaximized();
    if (maximized != _prefs.windowMaximized) {
      await _prefs.setWindowMaximized(maximized);
    }
    // A maximized window goes back to the frame it had before.
    if (maximized) return;
    final frame = await windowManager.getBounds();
    if (frame != _prefs.windowFrame) await _prefs.setWindowFrame(frame);
  }
}
