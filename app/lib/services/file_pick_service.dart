import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'folder_access_service.dart';

/// Result of a directory pick operation.
typedef PickResult = ({String? path, String? warning});

/// Service for picking directories via the OS file dialog.
class FilePickService {
  FilePickService({this.access});

  final FolderAccessService? access;

  /// Prompts the user to choose a directory.
  ///
  /// Returns a [PickResult] with [path] set on success, or [warning] set if
  /// the picked path is not accessible (e.g., an Android SAF `content://` URI
  /// or a folder that cannot be listed). Both are null when the person closes
  /// the dialog.
  Future<PickResult> pickDirectory({String? title}) async {
    final String? picked;
    try {
      picked = await FilePicker.getDirectoryPath(dialogTitle: title);
    } on PlatformException catch (e) {
      return (
        path: null,
        warning: 'The folder window could not be opened. '
            '${e.message ?? e.code}',
      );
    }
    if (picked == null) return (path: null, warning: null);

    final result = await checkFolder(picked);
    if (result.path != null) await access?.remember(result.path!);
    return result;
  }

  /// Checks that [picked] is a real folder this app can read.
  static Future<PickResult> checkFolder(String picked) async {
    const inaccessible = (
      path: null,
      warning: 'This folder can’t be read directly. '
          'Choose one stored on this device or on a connected drive.',
    );

    // Cloud providers hand back links such as content://… instead of a path.
    // Look for "://" rather than parsing a URI: "C:\Photos" parses as a URI
    // with the scheme "c", which used to rule out every folder on Windows.
    if (picked.contains('://')) return inaccessible;

    // Trial read: confirm we can actually enumerate the directory.
    try {
      await Directory(picked).list().take(1).toList();
    } on FileSystemException {
      return inaccessible;
    }

    return (path: picked, warning: null);
  }
}

/// Provider exposing the shared [FilePickService] instance.
final filePickServiceProvider = Provider<FilePickService>(
  (ref) => FilePickService(access: ref.read(folderAccessProvider)),
);
