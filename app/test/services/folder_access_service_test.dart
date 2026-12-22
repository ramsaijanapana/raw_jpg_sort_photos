import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:photo_sorter/services/folder_access_service.dart';
import 'package:photo_sorter/services/prefs_service.dart';

import '../core/file_helpers.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  late Directory tmp;
  late PrefsService prefs;

  /// What the native side was asked, as `method argument`.
  late List<String> asked;

  /// Plays the native side. Without this it is missing.
  void native(Object? Function(String method, Object? argument) answer) {
    messenger.setMockMethodCallHandler(FolderAccessService.channel,
        (call) async {
      asked.add([call.method, ?call.arguments].join(' '));
      return answer(call.method, call.arguments);
    });
  }

  setUp(() async {
    // On a Mac the folder for temporary files is reached through a link.
    tmp = Directory(
      Directory.systemTemp.createTempSync('access_').resolveSymbolicLinksSync(),
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    prefs = PrefsService(await SharedPreferences.getInstance());
    asked = [];
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        FolderAccessService.channel,
        null,
      ),
    );
  });

  String folder(String name) =>
      (Directory(p.join(tmp.path, name))..createSync()).path;

  /// Leaves [path] in the settings as an earlier run did.
  Future<void> reviewedEarlier(String path, {String? bookmark}) async {
    await prefs.setLastCullDir(path);
    if (bookmark != null) await prefs.setBookmark(path, bookmark);
  }

  group('On macOS', () {
    late FolderAccessService access;
    setUp(() => access = FolderAccessService(prefs, isMacOS: true));

    test('a picked folder is remembered with a bookmark', () async {
      native((method, _) => 'bookmark');
      await access.remember('/Volumes/Card/DCIM');
      expect(asked, ['createBookmark /Volumes/Card/DCIM']);
      expect(prefs.bookmarkFor('/Volumes/Card/DCIM'), 'bookmark');
    });

    test('a picked folder works without a bookmark until the app quits',
        () async {
      native((_, _) => throw PlatformException(code: 'no_access'));
      final path = folder('shoot');
      await access.remember(path);
      await prefs.setLastCullDir(path);
      expect(prefs.bookmarkFor(path), isNull);
      expect(prefs.lastCullDirIfExists, path);

      await access.restoreAll();
      expect(prefs.lastCullDirIfExists, isNull);
    });

    test('every saved folder is open again before one is offered', () async {
      final (iceland, lofoten) = (folder('Iceland'), folder('Lofoten'));
      await reviewedEarlier(lofoten, bookmark: 'L');
      await reviewedEarlier(iceland, bookmark: 'I');
      final cards = folder('cards');
      await prefs.setLastSortInput(cards);
      await prefs.setBookmark(cards, 'C');
      native(
        (_, bookmark) => {
          'path': switch (bookmark) {
            'L' => lofoten,
            'I' => iceland,
            _ => cards,
          },
        },
      );

      await access.restoreAll();
      expect(asked, unorderedEquals(
        ['startAccess I', 'startAccess L', 'startAccess C'],
      ));
      expect(prefs.recentCullDirs, [iceland, lofoten]);
      expect(prefs.lastCullDirIfExists, iceland);
      expect(prefs.lastSortInputIfExists, cards);
    });

    test('a folder that stays closed is not offered, but not forgotten',
        () async {
      final (disk, nas) = (folder('disk'), folder('nas'));
      await reviewedEarlier(disk, bookmark: 'D');
      await reviewedEarlier(nas, bookmark: 'N');
      native(
        (_, bookmark) => bookmark == 'D'
            ? {'path': disk}
            : throw PlatformException(code: 'no_access'),
      );

      await access.restoreAll();
      expect(prefs.recentCullDirs, [disk]);
      expect(prefs.lastCullDirIfExists, isNull);
      expect(prefs.bookmarkFor(nas), 'N');

      // Its drive is back. The others are open already.
      asked.clear();
      native((_, _) => {'path': nas});
      await access.restoreClosed();
      expect(asked, ['startAccess N']);
      expect(prefs.recentCullDirs, [nas, disk]);
      await access.restoreClosed();
      expect(asked, hasLength(1));
    });

    test('a closed folder is offered again once it was picked', () async {
      final path = folder('shoot');
      await reviewedEarlier(path, bookmark: 'old');
      native(
        (method, _) => method == 'createBookmark'
            ? 'new'
            : throw PlatformException(code: 'no_access'),
      );
      await access.restoreAll();
      expect(prefs.lastCullDirIfExists, isNull);

      await access.remember(path);
      expect(prefs.lastCullDirIfExists, path);
      expect(prefs.bookmarkFor(path), 'new');
    });

    test('a bookmark that is out of date is replaced', () async {
      final path = folder('shoot');
      await reviewedEarlier(path, bookmark: 'old');
      native((_, _) => {'path': path, 'bookmark': 'new'});
      await access.restoreAll();
      expect(prefs.bookmarkFor(path), 'new');
      expect(prefs.lastCullDirIfExists, path);
    });

    test('a folder that was renamed is followed', () async {
      final now = folder('Iceland 2026');
      final before = p.join(tmp.path, 'Iceland');
      await reviewedEarlier(before, bookmark: 'old');
      await prefs.setLastSortInput(before);
      native((_, _) => {'path': now, 'bookmark': 'new'});

      await access.restoreAll();
      expect(prefs.lastCullDirIfExists, now);
      expect(prefs.lastSortInputIfExists, now);
      expect(prefs.recentCullDirs, [now]);
      expect(prefs.bookmarkFor(now), 'new');
    });

    test('a folder that is reached through a link keeps its name', () async {
      final path = p.join(tmp.path, 'Current shoot');
      final target = folder('Iceland');
      if (linkOrSkip(path, target) == null) return;
      await reviewedEarlier(path, bookmark: 'old');
      native((_, _) => {'path': target, 'bookmark': 'new'});

      await access.restoreAll();
      expect(prefs.recentCullDirs, [path]);
      expect(prefs.bookmarkFor(path), 'new');
    });

    test('a folder in the Trash is not offered', () async {
      final before = p.join(tmp.path, 'Iceland');
      await reviewedEarlier(before, bookmark: 'I');
      folder('.Trash');
      final trashed = folder(p.join('.Trash', 'Iceland'));
      native((_, _) => {'path': trashed});

      await access.restoreAll();
      expect(prefs.lastCullDirIfExists, isNull);
      expect(prefs.lastCullDir, before);
      expect(prefs.bookmarkFor(before), 'I');
    });

    test('nothing breaks when the native side is missing', () async {
      final path = folder('shoot');
      await reviewedEarlier(path, bookmark: 'B');
      await access.remember('/elsewhere');
      await access.restore(path);
      await access.restoreAll();
      expect(await access.reveal(path), isFalse);
      expect(prefs.bookmarkFor('/elsewhere'), isNull);
    });

    test('folders are shown in the Finder', () async {
      expect(access.canReveal, isTrue);
      expect(access.fileManagerName, 'Finder');

      native((_, _) => true);
      expect(await access.reveal('/shoot/RAW'), isTrue);
      expect(asked, ['reveal /shoot/RAW']);

      native((_, _) => false);
      expect(await access.reveal('/gone'), isFalse);
      native((_, _) => throw PlatformException(code: 'no_access'));
      expect(await access.reveal('/gone'), isFalse);
    });
  });

  group('On iOS', () {
    late FolderAccessService access;
    setUp(() {
      access = FolderAccessService(prefs, isMacOS: false, isIOS: true);
    });

    const inFiles = '/private/var/mobile/Containers/Shared/AppGroup/1/Shoot';

    test('picking a folder remembers it', () async {
      native((_, _) => {'path': inFiles, 'bookmark': 'B'});
      expect(access.hasPicker, isTrue);
      expect(await access.pickFolder(), inFiles);
      expect(prefs.bookmarkFor(inFiles), 'B');

      await access.remember(inFiles);
      expect(asked, ['pickFolder']);
    });

    test('a folder without a bookmark can be used for this run', () async {
      native((_, _) => {'path': inFiles});
      expect(await access.pickFolder(), inFiles);
      expect(prefs.bookmarkFor(inFiles), isNull);
    });

    test('closing the picker chooses nothing', () async {
      native((_, _) => null);
      expect(await access.pickFolder(), isNull);
      expect(prefs.savedFolders, isEmpty);
    });

    test('a picker that cannot be shown is reported', () async {
      native((_, _) => throw PlatformException(code: 'no_screen'));
      await expectLater(access.pickFolder(), throwsA(isA<PlatformException>()));
    });

    test('a folder has one name, with or without /private', () async {
      final withoutPrivate = inFiles.replaceFirst('/private', '');
      native((_, _) => {'path': withoutPrivate, 'bookmark': 'B'});
      expect(await access.pickFolder(), inFiles);
      await prefs.setLastCullDir(inFiles);

      native((_, _) => {'path': withoutPrivate});
      await access.restoreAll();
      expect(prefs.lastCullDir, inFiles);
      expect(prefs.savedFolders, {inFiles});
      expect(prefs.closedFolders, isEmpty);
    });

    test('folders are open again before one is offered', () async {
      final path = folder('shoot');
      await reviewedEarlier(path, bookmark: 'B');
      native((_, _) => throw PlatformException(code: 'no_access'));
      await access.restoreAll();
      expect(prefs.lastCullDirIfExists, isNull);

      native((_, _) => {'path': path});
      await access.restoreAll();
      expect(prefs.lastCullDirIfExists, path);
    });
  });

  group('On Windows', () {
    /// Everything that was started, and where.
    late List<String> started;
    late bool canStart;
    late FolderAccessService access;

    setUp(() {
      started = [];
      canStart = true;
      access = FolderAccessService(
        prefs,
        isMacOS: false,
        isIOS: false,
        isWindows: true,
        start: (program, arguments, {workingDirectory, mode = .normal}) async {
          if (!canStart) throw ProcessException(program, arguments);
          started.add('$program $arguments in $workingDirectory, $mode');
        },
      );
    });

    test('folders are shown in Explorer, whatever they are called', () async {
      expect(access.canReveal, isTrue);
      expect(access.fileManagerName, 'Explorer');

      const path = r'D:\Photos\2024-05-01,Iceland /e,C:\ =';
      expect(await access.reveal(path), isTrue);
      // Explorer never has to read the path, only to be in it.
      expect(started, ['explorer.exe [.] in $path, detached']);
    });

    test('a folder that is gone is not said to be shown', () async {
      canStart = false;
      expect(await access.reveal(r'E:\gone'), isFalse);
    });
  });

  test('everywhere else folders need nothing', () async {
    final access = FolderAccessService(prefs, isMacOS: false, isIOS: false);
    native((_, _) => fail('There is no native side to ask'));
    final path = folder('shoot');
    await access.remember(path);
    await prefs.setLastCullDir(path);
    await access.restoreAll();
    await access.restore(path);
    expect(asked, isEmpty);
    expect(access.hasPicker, isFalse);
    expect(prefs.lastCullDirIfExists, path);
  });
}
