import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:photo_sorter/services/file_pick_service.dart';
import 'package:photo_sorter/services/prefs_service.dart';

export '../core/file_helpers.dart';

/// The controllers as the app has them, with [settings] from an earlier run.
/// Only the system's window for choosing a folder is stood in for.
Future<ProviderContainer> startApp({
  Map<String, Object> settings = const {},
  List<Override> overrides = const [],
}) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(settings);
  final prefs = PrefsService(await SharedPreferences.getInstance());
  final container = ProviderContainer(
    overrides: [
      prefsServiceProvider.overrideWithValue(prefs),
      filePickServiceProvider.overrideWithValue(FakeFolderWindow()),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// The window for choosing a folder. It stays open until the test answers.
class FakeFolderWindow extends FilePickService {
  Completer<PickResult>? _open;

  @override
  Future<PickResult> pickDirectory({String? title}) =>
      (_open = Completer()).future;

  void choose(String path) => _open!.complete((path: path, warning: null));
  void refuse(String why) => _open!.complete((path: null, warning: why));
  void close() => _open!.complete((path: null, warning: null));
}

FakeFolderWindow folderWindowOf(ProviderContainer container) =>
    container.read(filePickServiceProvider) as FakeFolderWindow;

/// Waits until [isTrue], for as long as a busy computer may need.
Future<void> until(bool Function() isTrue) async {
  final patience = Stopwatch()..start();
  while (!isTrue()) {
    if (patience.elapsed > const Duration(seconds: 10)) {
      fail('Waited too long');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// The names of the files in [folder] and its subfolders, in order.
List<String> namesIn(Directory folder) => [
      for (final entity in folder.listSync(recursive: true))
        if (entity is File)
          entity.path.substring(folder.path.length + 1).replaceAll(r'\', '/'),
    ]..sort();
