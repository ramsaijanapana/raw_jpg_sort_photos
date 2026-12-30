import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'folder_access_service.dart';

/// Result of a directory pick operation.
typedef PickResult = ({String? path, String? warning});

/// Service for picking directories via the OS file dialog.
class FilePickService {
  FilePickService({this.access});

  final FolderAccessService? access;

  final _sinceRequest = Stopwatch();

  /// Prompts the user to choose a directory.
  ///
  /// Returns a [PickResult] with [path] set on success, or [warning] set if
  /// the picked path is not accessible (e.g., an Android SAF `content://` URI
  /// or a folder that cannot be listed). Both are null when the person closes
  /// the dialog, and at once when this is the second click of a double click.
  Future<PickResult> pickDirectory({String? title}) async {
    // No longer than that, or a window that got lost behind others would keep
    // the person from choosing.
    if (_sinceRequest.isRunning &&
        _sinceRequest.elapsed < const Duration(seconds: 1)) {
      return (path: null, warning: null);
    }
    _sinceRequest
      ..reset()
      ..start();

    final access = this.access;
    final String? picked;
    try {
      picked = access != null && access.hasPicker
          ? await access.pickFolder()
          : await FilePicker.getDirectoryPath(dialogTitle: title);
    } catch (e) {
      debugPrint('Could not show the folder window: $e');
      return (
        path: null,
        // Linux has no such window without a desktop portal, and no restart
        // brings one.
        warning: !kIsWeb && Platform.isLinux
            ? 'The folder window could not be opened. '
                'Drag a folder onto this window instead.'
            : 'The folder window could not be opened. '
                'Restart the app and try again.',
      );
    }
    if (picked == null) return (path: null, warning: null);

    final result = await checkFolder(picked);
    if (result.path != null) await access?.remember(result.path!);
    return result;
  }

  /// Checks that [picked] is a real folder this app can read.
  static Future<PickResult> checkFolder(String picked) async {
    PickResult refuse(String warning) => (path: null, warning: warning);

    // Cloud providers hand back links such as content://… instead of a path.
    // Look for "://" rather than parsing a URI: "C:\Photos" parses as one with
    // the scheme "c".
    if (picked.contains('://')) {
      return refuse('This folder can’t be read directly. '
          'Choose one stored on this device or on a connected drive.');
    }

    final name = '“${p.basename(picked)}”';
    if (await FileSystemEntity.isFile(picked)) {
      return refuse('$name is not a folder. Choose the folder it is in.');
    }

    // Trial read: confirm we can actually enumerate the directory.
    try {
      await Directory(picked).list().take(1).toList();
    } on PathNotFoundException {
      return refuse('$name could not be found. '
          'Connect the drive it is on, or choose another folder.');
    } on PathAccessException {
      return refuse(
        !kIsWeb && Platform.isMacOS
            // Dropping a photo does not let the app into the folder around it.
            ? 'Photo Sorter can only open $name once you choose the folder '
                'itself. Drop the folder here, or pick it with the button.'
            : '$name can’t be opened. '
                'Check who is allowed to read it, or choose another folder.',
      );
    } on FileSystemException {
      return refuse('$name can’t be read. '
          'Check the drive it is on, or choose another folder.');
    }

    return (path: picked, warning: null);
  }
}

/// Provider exposing the shared [FilePickService] instance.
final filePickServiceProvider = Provider<FilePickService>(
  (ref) => FilePickService(access: ref.read(folderAccessProvider)),
);
