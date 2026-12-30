import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:photo_sorter/services/prefs_service.dart';

Future<PrefsService> makePrefs([Map<String, Object> saved = const {}]) async {
  SharedPreferences.setMockInitialValues(saved);
  return PrefsService(await SharedPreferences.getInstance());
}

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('prefs_');
    addTearDown(() => tmp.deleteSync(recursive: true));
  });

  String folder(String name) =>
      (Directory(p.join(tmp.path, name))..createSync()).path;

  test('starts with sensible choices and no folders', () async {
    final prefs = await makePrefs();
    expect(prefs.lastCullDirIfExists, isNull);
    expect(prefs.lastSortInputIfExists, isNull);
    expect(prefs.recentCullDirs, isEmpty);
    expect(prefs.showExif, isTrue);
    expect(prefs.sortSidecars, isTrue);
    expect(prefs.sortKeepBoth, isFalse);
    expect(prefs.exportJpgs, isTrue);
    expect(prefs.exportSidecars, isTrue);
    expect(prefs.contactSheet, isFalse);
    expect(prefs.windowFrame, isNull);
    expect(prefs.windowMaximized, isFalse);
  });

  group('Recent folders', () {
    test('come newest first, each of them once', () async {
      final prefs = await makePrefs();
      final (a, b, c) = (folder('a'), folder('b'), folder('c'));
      for (final path in [a, b, c, a]) {
        await prefs.setLastCullDir(path);
      }
      expect(prefs.recentCullDirs, [a, c, b]);
      expect(prefs.lastCullDirIfExists, a);
    });

    test('stop at the limit', () async {
      final prefs = await makePrefs();
      final all = [
        for (var i = 0; i < maxRecentFolders + 2; i++) folder('shoot $i'),
      ];
      for (final path in all) {
        await prefs.setLastCullDir(path);
      }
      expect(
        prefs.recentCullDirs,
        all.reversed.take(maxRecentFolders).toList(),
      );
    });

    test('leave out a folder while it is missing', () async {
      final prefs = await makePrefs();
      final (card, disk) = (folder('card'), folder('disk'));
      await prefs.setLastCullDir(disk);
      await prefs.setLastCullDir(card);

      Directory(card).deleteSync();
      expect(prefs.recentCullDirs, [disk]);
      expect(prefs.lastCullDirIfExists, isNull);

      // The memory card is back in its reader.
      Directory(card).createSync();
      expect(prefs.recentCullDirs, [card, disk]);
      expect(prefs.lastCullDirIfExists, card);
    });

    test('leave out a folder that is there but closed to the app', () async {
      final prefs = await makePrefs();
      final path = folder('shoot');
      await prefs.setLastCullDir(path);
      await prefs.setLastSortInput(path);

      prefs.closedFolders.add(path);
      expect(prefs.recentCullDirs, isEmpty);
      expect(prefs.lastCullDirIfExists, isNull);
      expect(prefs.lastSortInputIfExists, isNull);
    });

    test('start with the folder that was saved before there was a list',
        () async {
      final path = folder('shoot');
      final prefs = await makePrefs({'lastCullDir': path});
      expect(prefs.recentCullDirs, [path]);
    });
  });

  group('Bookmarks', () {
    test('are kept for folders that can still be offered', () async {
      final prefs = await makePrefs();
      await prefs.setBookmark('/sorted', 'S');
      await prefs.setLastSortInput('/sorted');
      await prefs.setBookmark('/reviewed', 'R');
      await prefs.setLastCullDir('/reviewed');
      // Picked once as the place to export to.
      await prefs.setBookmark('/export', 'E');
      expect(prefs.bookmarkFor('/export'), 'E');

      await prefs.setBookmark('/next', 'N');
      expect(prefs.bookmarkFor('/sorted'), 'S');
      expect(prefs.bookmarkFor('/reviewed'), 'R');
      expect(prefs.bookmarkFor('/export'), isNull);
      expect(prefs.bookmarkFor('/next'), 'N');
    });

    for (final damaged in ['{"/shoot": "abc', '["/shoot"]', '{"/shoot": 7}']) {
      test('start afresh after $damaged', () async {
        final prefs = await makePrefs({'folderBookmarks': damaged});
        expect(prefs.bookmarkFor('/shoot'), isNull);
        await prefs.setBookmark('/shoot', 'new');
        expect(prefs.bookmarkFor('/shoot'), 'new');
      });
    }
  });

  group('A folder that was renamed', () {
    test('keeps its place everywhere', () async {
      final prefs = await makePrefs();
      final (iceland, lofoten) = (folder('Iceland'), folder('Lofoten'));
      final iceland2026 = folder('Iceland 2026');
      await prefs.setLastSortInput(iceland);
      await prefs.setLastCullDir(iceland);
      await prefs.setLastCullDir(lofoten);
      await prefs.setBookmark(iceland, 'I');
      await prefs.setBookmark(lofoten, 'L');

      await prefs.moveFolder(iceland, iceland2026);
      expect(prefs.recentCullDirs, [lofoten, iceland2026]);
      expect(prefs.lastCullDir, lofoten);
      expect(prefs.lastSortInput, iceland2026);
      expect(prefs.bookmarkFor(iceland), isNull);
      expect(prefs.bookmarkFor(iceland2026), 'I');
      expect(prefs.bookmarkFor(lofoten), 'L');
    });

    test('is not listed twice when its new place was known already', () async {
      final prefs = await makePrefs();
      final (old, now) = (folder('old'), folder('now'));
      await prefs.setLastCullDir(now);
      await prefs.setLastCullDir(old);

      await prefs.moveFolder(old, now);
      expect(prefs.recentCullDirs, [now]);
      expect(prefs.lastCullDir, now);
    });
  });

  group('The window', () {
    test('comes back as it was', () async {
      final prefs = await makePrefs();
      const frame = Rect.fromLTWH(-1280.5, 20, 1100, 760);
      await prefs.setWindowFrame(frame);
      await prefs.setWindowMaximized(true);
      expect(prefs.windowFrame, frame);
      expect(prefs.windowMaximized, isTrue);
    });

    for (final damaged in [
      <String>[],
      ['1', '2', '3'],
      ['1', '2', '3', 'wide'],
    ]) {
      test('has no frame after $damaged', () async {
        final prefs = await makePrefs({'windowFrame': damaged});
        expect(prefs.windowFrame, isNull);
      });
    }
  });

  group('Opening the settings', () {
    /// Reads [file] the way the package does on Windows and Linux.
    Future<SharedPreferences> Function() reading(File file) => () async {
          final values = file.existsSync()
              ? (jsonDecode(file.readAsStringSync()) as Map)
                  .cast<String, Object>()
              : <String, Object>{};
          SharedPreferences.setMockInitialValues(values);
          return SharedPreferences.getInstance();
        };

    test('leaves a good file alone', () async {
      final file = File(p.join(tmp.path, 'settings.json'))
        ..writeAsStringSync('{"showExif": false}');
      final prefs = await PrefsService.open(load: reading(file), file: file);
      expect(prefs.showExif, isFalse);
      expect(file.existsSync(), isTrue);
    });

    test('sets a damaged file aside and starts afresh', () async {
      const damaged = '{"showExif": false, "lastCullDir": "/Vol';
      final file = File(p.join(tmp.path, 'settings.json'))
        ..writeAsStringSync(damaged);
      final prefs = await PrefsService.open(load: reading(file), file: file);
      expect(prefs.showExif, isTrue);
      expect(file.existsSync(), isFalse);
      expect(File('${file.path}.damaged').readAsStringSync(), damaged);
    });

    test('still works for this run when nothing can be read', () async {
      final prefs = await PrefsService.open(
        load: () => throw const FileSystemException('Cannot open file'),
        file: File(p.join(tmp.path, 'not there', 'settings.json')),
      );
      expect(prefs.showExif, isTrue);
      await prefs.setShowExif(false);
      expect(prefs.showExif, isFalse);
    });
  });
}
