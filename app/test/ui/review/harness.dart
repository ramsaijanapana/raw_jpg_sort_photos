import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:photo_sorter/core/exif_reader.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/services/file_pick_service.dart';
import 'package:photo_sorter/services/folder_access_service.dart';
import 'package:photo_sorter/services/prefs_service.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/shell_controller.dart';
import 'package:photo_sorter/ui/app_shell.dart';
import 'package:photo_sorter/ui/review/review_screen.dart';
import 'package:photo_sorter/ui/theme.dart';

/// Loads the fonts of the app. Without them every letter is a square, and a
/// test on what fits says little.
Future<void> loadAppFonts() async {
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json'));
  for (final entry in (manifest as List).cast<Map<String, dynamic>>()) {
    final loader = FontLoader(entry['family'] as String);
    for (final font in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

/// `DSC0001` for 1.
String nameOf(int number) => 'DSC${number.toString().padLeft(4, '0')}';

/// A folder with [count] photos named by [nameOf], as RAW+JPG pairs unless
/// their number says otherwise. The files hold no picture.
Directory makeShoot(
  int count, {
  Set<int> rawOnly = const {},
  Set<int> jpgOnly = const {},
  Map<int, String> decisions = const {},
}) {
  final dir = Directory.systemTemp.createTempSync('review_test_');
  addTearDown(() async {
    // The last decision may still be on its way into the folder.
    for (var tries = 0; dir.existsSync() && tries < 20; tries++) {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  });
  for (var i = 1; i <= count; i++) {
    for (final extension in ['ARW', 'JPG']) {
      if (extension == 'JPG' && rawOnly.contains(i)) continue;
      if (extension == 'ARW' && jpgOnly.contains(i)) continue;
      File(p.join(dir.path, '${nameOf(i)}.$extension')).writeAsBytesSync([i]);
    }
  }
  if (decisions.isNotEmpty) {
    final entries = [
      for (final MapEntry(key: number, value: decision) in decisions.entries)
        '"${nameOf(number)}":"$decision"',
    ];
    File(p.join(dir.path, 'cull_session.json'))
        .writeAsStringSync('{${entries.join(',')}}');
  }
  return dir;
}

/// What the camera wrote about every photo of a test.
const exposure = ExifSummary(
  camera: 'ILCE-7M4',
  shutter: '1/500s',
  aperture: 'f/8',
  iso: 'ISO 100',
  focal: '85mm',
  lens: 'FE 85mm F1.8',
  bias: '+0.7 EV',
);

/// Lets a test put the screen into a state that is hard to bring about.
class TestCullController extends CullController {
  void change(CullState Function(CullState) change) => state = change(state);
}

/// Answers the folder window with [path] or [warning], or closes it.
class FakeFilePick extends FilePickService {
  String? path;
  String? warning;

  @override
  Future<PickResult> pickDirectory({String? title}) async =>
      (path: path, warning: warning);
}

/// Notes which folders it was asked to show, and fails to when told so.
class FakeFolderAccess extends FolderAccessService {
  FakeFolderAccess(super.prefs);

  final revealed = <String>[];
  bool fails = false;

  @override
  bool get canReveal => true;

  @override
  String get fileManagerName => 'file manager';

  @override
  Future<bool> reveal(String path) async {
    revealed.add(path);
    return !fails;
  }
}

/// A plain picture of [width] by [height] pixels.
Future<PreviewData> makePreview(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xFF336699), BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return PreviewData(
    bytes: Uint8List.sublistView(png!),
    width: width,
    height: height,
  );
}

/// The Review screen in a window of a given size, and what a test needs to
/// know about it.
class ReviewTester {
  ReviewTester._(this.tester, this.container, this._inApp);

  /// Shows the screen alone, or with the navigation of the app around it when
  /// [inApp] is set.
  ///
  /// Previews stay forever unread unless [previews] answers for a path,
  /// because files can't be read in the fake time of a widget test. All photos
  /// have the same [exposure] unless [details] answers.
  static Future<ReviewTester> pump(
    WidgetTester tester, {
    bool inApp = false,
    Directory? folder,
    Size size = const Size(1100, 760),
    double textScale = 1,
    double pixelRatio = 1,
    Map<String, Object> prefs = const {},
    FutureOr<PreviewData?> Function(String path)? previews,
    FutureOr<ExifSummary?> Function(String path)? details,
    List<Override> overrides = const [],
  }) async {
    tester.view
      ..devicePixelRatio = pixelRatio
      ..physicalSize = size * pixelRatio;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    SharedPreferences.setMockInitialValues(prefs);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        prefsServiceProvider.overrideWithValue(
          PrefsService(await SharedPreferences.getInstance()),
        ),
        filePickServiceProvider.overrideWithValue(FakeFilePick()),
        folderAccessProvider.overrideWith(
          (ref) => FakeFolderAccess(ref.read(prefsServiceProvider)),
        ),
        cullControllerProvider.overrideWith(TestCullController.new),
        previewProvider.overrideWith(
          (_, path) => previews == null
              ? Completer<PreviewData?>().future
              : previews(path),
        ),
        exifProvider.overrideWith(
          (_, path) => details == null ? exposure : details(path),
        ),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    container.read(shellTabProvider.notifier).show(ShellTab.review);
    final review = ReviewTester._(tester, container, inApp);
    await review.show();
    if (folder != null) await review.open(folder);
    return review;
  }

  final WidgetTester tester;
  final ProviderContainer container;
  final bool _inApp;

  Future<void> show({bool active = true}) => tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(),
            home: _inApp
                ? const AppShell()
                : Scaffold(body: ReviewScreen(active: active)),
          ),
        ),
      );

  Future<void> open(Directory folder) async {
    await tester.runAsync(() => controller.openFolder(folder.path));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  CullState get state => container.read(cullControllerProvider);
  TestCullController get controller =>
      container.read(cullControllerProvider.notifier) as TestCullController;
  PrefsService get prefs => container.read(prefsServiceProvider);
  FakeFilePick get filePick =>
      container.read(filePickServiceProvider) as FakeFilePick;
  FakeFolderAccess get folderAccess =>
      container.read(folderAccessProvider) as FakeFolderAccess;

  /// Number of the current photo, as in [nameOf].
  int get current => state.index + 1;

  CullFlag decisionOn(int number) => state.flagOf(state.pairs[number - 1]);

  /// Has the thumbnail of photo [number] ready for the next widget to show it,
  /// as a plain picture of [width] by [height] pixels.
  Future<void> giveThumbnail(
    int number, {
    int width = 256,
    int height = 171,
  }) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFF996633), BlendMode.src);
    final picture = recorder.endRecording();
    final image = await tester.runAsync(() => picture.toImage(width, height));
    final thumbnail = PhotoThumbnail(state.pairs[number - 1]);
    imageCache
      ..evict(thumbnail)
      ..putIfAbsent(
        thumbnail,
        () => OneFrameImageStreamCompleter(
          SynchronousFuture(ImageInfo(image: image!)),
        ),
      );
    addTearDown(imageCache.clear);
  }

  /// Presses and lets go of [key], and waits for as long as a decision is
  /// shown.
  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle();
  }

  /// Presses [key] together with [modifier].
  Future<void> pressWith(
    LogicalKeyboardKey modifier,
    LogicalKeyboardKey key,
  ) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    await settle();
  }

  /// Holds [key] down long enough for it to repeat [times].
  Future<void> hold(LogicalKeyboardKey key, {int times = 5}) async {
    await tester.sendKeyDownEvent(key);
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.sendKeyRepeatEvent(key);
    }
    await tester.sendKeyUpEvent(key);
    await settle();
  }

  /// Time for a decision to be shown and for every movement to end. Never
  /// `pumpAndSettle`: a spinner over a preview turns for as long as a test
  /// can wait.
  Future<void> settle() async {
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Lets files be read and pictures be decoded until [done], or for a moment.
  /// Both take real time, which does not pass in a widget test by itself.
  Future<void> catchUp([bool Function()? done]) async {
    final rounds = done == null ? 10 : 500;
    for (var i = 0; i < rounds && !(done?.call() ?? false); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump();
  }

  /// Waits until [folder] is open and its photos are there.
  Future<void> opened(Directory folder) =>
      catchUp(() => !state.loading && state.dir?.path == folder.path);
}
