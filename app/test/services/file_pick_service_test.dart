import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:photo_sorter/services/file_pick_service.dart';
import 'package:photo_sorter/services/folder_access_service.dart';
import 'package:photo_sorter/services/prefs_service.dart';

/// A folder that answers with [_error] when it is opened, or is empty.
class FakeFolder extends Fake implements Directory {
  FakeFolder([this._error]);

  final FileSystemException? _error;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) =>
      _error == null ? const Stream.empty() : Stream.error(_error);
}

/// Checks [path] as if it led to [folder], whatever is on this disk.
Future<PickResult> check(String path, FakeFolder folder) =>
    IOOverrides.runZoned(
      () => FilePickService.checkFolder(path),
      createDirectory: (_) => folder,
      fseGetType: (_, _) async => FileSystemEntityType.directory,
    );

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  late Directory tmp;

  setUp(() {
    // On a Mac the folder for temporary files is reached through a link.
    tmp = Directory(
      Directory.systemTemp.createTempSync('pick_').resolveSymbolicLinksSync(),
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
  });

  group('Checking a folder', () {
    test('accepts one that can be read, also when it is empty', () async {
      expect(
        await FilePickService.checkFolder(tmp.path),
        (path: tmp.path, warning: null),
      );
      File(p.join(tmp.path, 'IMG_0001.ARW')).writeAsStringSync('raw');
      expect(
        await FilePickService.checkFolder(tmp.path),
        (path: tmp.path, warning: null),
      );
    });

    test('accepts Windows paths', () async {
      for (final path in [r'C:\Photos\Iceland', 'D:\\', r'\\nas\photos']) {
        expect(await check(path, FakeFolder()), (path: path, warning: null));
      }
    });

    test('refuses a link to a cloud folder', () async {
      final result = await FilePickService.checkFolder(
        'content://com.android.externalstorage.documents/tree/primary%3ADCIM',
      );
      expect(result.path, isNull);
      expect(
        result.warning,
        'This folder can’t be read directly. '
        'Choose one stored on this device or on a connected drive.',
      );
    });

    test('says which folder is gone', () async {
      final result =
          await FilePickService.checkFolder(p.join(tmp.path, 'Iceland'));
      expect(result.path, isNull);
      expect(
        result.warning,
        '“Iceland” could not be found. '
        'Connect the drive it is on, or choose another folder.',
      );
    });

    test('says when it is a file', () async {
      final photo = File(p.join(tmp.path, 'IMG_0001.ARW'))
        ..writeAsStringSync('raw');
      final result = await FilePickService.checkFolder(photo.path);
      expect(result.path, isNull);
      expect(
        result.warning,
        '“IMG_0001.ARW” is not a folder. Choose the folder it is in.',
      );
    });

    test('says which folder is closed to the app', () async {
      final result = await check(
        '/photos/Iceland',
        FakeFolder(
          const PathAccessException(
            '/photos/Iceland',
            OSError('Permission denied', 13),
          ),
        ),
      );
      expect(result.path, isNull);
      expect(result.warning, contains('“Iceland”'));
      expect(result.warning, isNot(contains('Permission denied')));
    });

    test('says which folder is on a drive that does not answer', () async {
      final result = await check(
        '/photos/Iceland',
        FakeFolder(
          const FileSystemException(
            'Directory listing failed',
            '/photos/Iceland',
            OSError('Input/output error', 5),
          ),
        ),
      );
      expect(result.path, isNull);
      expect(
        result.warning,
        '“Iceland” can’t be read. '
        'Check the drive it is on, or choose another folder.',
      );
    });
  });

  group('Picking a folder', () {
    late PrefsService prefs;

    void onIOS(FutureOr<Object?> Function() pickFolder) {
      messenger.setMockMethodCallHandler(
        FolderAccessService.channel,
        (call) async => call.method == 'pickFolder' ? await pickFolder() : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          FolderAccessService.channel,
          null,
        ),
      );
    }

    late FilePickService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = PrefsService(await SharedPreferences.getInstance());
      service = FilePickService(
        access: FolderAccessService(prefs, isMacOS: false, isIOS: true),
      );
    });

    test('uses the picker that opens the folder on iOS', () async {
      onIOS(() => {'path': tmp.path, 'bookmark': 'B'});
      expect(await service.pickDirectory(), (path: tmp.path, warning: null));
      expect(prefs.bookmarkFor(tmp.path), 'B');
    });

    test('is quiet when the picker is closed', () async {
      onIOS(() => null);
      expect(await service.pickDirectory(), (path: null, warning: null));
    });

    test('opens one picker for a double click, and later on another',
        () async {
      final open = <Completer<Object?>>[];
      onIOS(() {
        open.add(Completer());
        return open.last.future;
      });
      final first = service.pickDirectory();
      expect(await service.pickDirectory(), (path: null, warning: null));
      expect(open, hasLength(1));

      // The first may have got lost behind another window.
      await Future<void>.delayed(const Duration(seconds: 1));
      final second = service.pickDirectory();
      await Future<void>.delayed(Duration.zero);
      expect(open, hasLength(2));
      for (final picker in open) {
        picker.complete({'path': tmp.path, 'bookmark': 'B'});
      }
      expect(await first, (path: tmp.path, warning: null));
      expect(await second, (path: tmp.path, warning: null));
    });

    test('says so when the picker does not open', () async {
      onIOS(() => throw PlatformException(code: 'no_screen', message: 'nil'));
      for (final service in [service, FilePickService()]) {
        final result = await service.pickDirectory();
        expect(result.path, isNull);
        expect(
          result.warning,
          startsWith('The folder window could not be opened. '),
        );
        expect(result.warning, isNot(contains('nil')));
      }
    });
  });
}
