import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:photo_sorter/services/desktop_window.dart';
import 'package:photo_sorter/services/prefs_service.dart';

void main() {
  group('The window opens', () {
    /// A screen of 1920 by 1080 with a taskbar at the bottom.
    const screen = Rect.fromLTWH(0, 0, 1920, 1040);

    test('in the middle the first time', () {
      expect(
        openingFrame(screen),
        const Rect.fromLTWH(410, 140, 1100, 760),
      );
    });

    test('where it was left', () {
      const last = Rect.fromLTWH(12, 34, 1400, 900);
      expect(openingFrame(screen, last: last), last);
    });

    test('on the screen it was left on, also left of the main one', () {
      const left = Rect.fromLTWH(-1920, 0, 1920, 1040);
      const last = Rect.fromLTWH(-1800, 50, 1000, 700);
      expect(openingFrame(left, last: last), last);
    });

    test('in the middle, at its size, when its screen is gone', () {
      const last = Rect.fromLTWH(2500, 100, 1400, 900);
      expect(
        openingFrame(screen, last: last),
        const Rect.fromLTWH(260, 70, 1400, 900),
      );
    });

    test('completely on the screen when it reached over the edge', () {
      expect(
        openingFrame(
          screen,
          last: const Rect.fromLTWH(1300, -40, 1000, 700),
        ),
        const Rect.fromLTWH(920, 0, 1000, 700),
      );
    });

    test('no larger than the screen', () {
      // 1920 by 1080 at 150 %: the size of the first start does not fit.
      const small = Rect.fromLTWH(0, 0, 1280, 680);
      expect(openingFrame(small), const Rect.fromLTWH(90, 0, 1100, 680));
      expect(
        openingFrame(small, last: const Rect.fromLTWH(0, 0, 2560, 1400)),
        small,
      );
      // Smaller than the smallest window.
      const tiny = Rect.fromLTWH(0, 0, 640, 480);
      expect(openingFrame(tiny), tiny);
      expect(smallestWindow(tiny), tiny.size);
    });

    test('no smaller than the smallest window', () {
      expect(smallestWindow(screen), const Size(720, 600));
      expect(
        openingFrame(screen, last: const Rect.fromLTWH(100, 100, 160, 28)),
        const Rect.fromLTWH(100, 100, 720, 600),
      );
    });
  });

  group('While the app runs', () {
    const channel = MethodChannel('window_manager');
    late PrefsService prefs;
    late DesktopWindow window;

    /// What the window looks like to the system.
    late Rect frame;
    late Set<String> state;

    setUp(() async {
      final messenger = TestWidgetsFlutterBinding.ensureInitialized()
          .defaultBinaryMessenger
        ..setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'getBounds'
              ? {
                  'x': frame.left,
                  'y': frame.top,
                  'width': frame.width,
                  'height': frame.height,
                }
              : state.contains(call.method),
        );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      prefs = PrefsService(await SharedPreferences.getInstance());
      window = DesktopWindow(prefs);
      frame = const Rect.fromLTWH(10, 20, 1200, 800);
      state = {};
    });

    testWidgets('its frame is saved once it comes to rest', (tester) async {
      window.onWindowEvent('move');
      await tester.pump(const Duration(milliseconds: 300));
      frame = const Rect.fromLTWH(50, 60, 1200, 800);
      window.onWindowEvent('move');
      await tester.pump(const Duration(milliseconds: 300));
      expect(prefs.windowFrame, isNull);

      await tester.pump(const Duration(milliseconds: 300));
      expect(prefs.windowFrame, frame);
      expect(prefs.windowMaximized, isFalse);
    });

    testWidgets('a maximized window keeps the frame it goes back to',
        (tester) async {
      final before = frame;
      window.onWindowEvent('resized');
      await tester.pump(const Duration(seconds: 1));

      state = {'isMaximized'};
      frame = const Rect.fromLTWH(0, 0, 1920, 1040);
      window.onWindowEvent('maximize');
      await tester.pump(const Duration(seconds: 1));
      expect(prefs.windowMaximized, isTrue);
      expect(prefs.windowFrame, before);

      state = {};
      frame = before;
      window.onWindowEvent('unmaximize');
      await tester.pump(const Duration(seconds: 1));
      expect(prefs.windowMaximized, isFalse);
      expect(prefs.windowFrame, before);
    });

    testWidgets('a minimized or full screen window changes nothing',
        (tester) async {
      final before = frame;
      window.onWindowEvent('resized');
      await tester.pump(const Duration(seconds: 1));

      for (final hidden in ['isMinimized', 'isFullScreen']) {
        state = {hidden};
        // Where Windows puts minimized windows.
        frame = const Rect.fromLTWH(-32000, -32000, 160, 28);
        window.onWindowEvent('minimize');
        await tester.pump(const Duration(seconds: 1));
        expect(prefs.windowFrame, before);
        expect(prefs.windowMaximized, isFalse);
      }
    });
  });
}
