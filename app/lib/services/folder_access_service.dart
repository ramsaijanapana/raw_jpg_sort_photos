import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'prefs_service.dart';

/// Starts a program, as [Process.start] does.
typedef StartProgram = Future<void> Function(
  String program,
  List<String> arguments, {
  String? workingDirectory,
  ProcessStartMode mode,
});

/// Keeps access to the folders a person picked, and shows folders in the
/// system file manager.
///
/// macOS and iOS let the app into a folder when the person picks it, and only
/// until the app quits. The way back in is a bookmark made in between, which
/// this class saves and hands back in the next run. Every other platform needs
/// nothing, so there these calls do nothing.
class FolderAccessService {
  FolderAccessService(
    this._prefs, {
    bool? isMacOS,
    bool? isIOS,
    bool? isWindows,
    this._start = Process.start,
  })  : _isMacOS = isMacOS ?? (!kIsWeb && Platform.isMacOS),
        _isIOS = isIOS ?? (!kIsWeb && Platform.isIOS),
        _isWindows = isWindows ?? (!kIsWeb && Platform.isWindows);

  /// Answered by MainFlutterWindow.swift and AppDelegate.swift.
  static const channel = MethodChannel('photo_sorter/folder_access');

  final PrefsService _prefs;
  final bool _isMacOS;
  final bool _isIOS;
  final bool _isWindows;
  final StartProgram _start;

  /// Whether folders have to be picked with [pickFolder] on this platform.
  bool get hasPicker => _isIOS;

  /// Shows the system's folder picker and lets the app into the folder that is
  /// chosen. Returns null when the person closes it, and throws a
  /// [PlatformException] when it cannot be shown.
  Future<String?> pickFolder() async {
    final picked =
        await channel.invokeMapMethod<String, String>('pickFolder');
    if (picked == null) return null;
    final path = _onePath(picked['path']!);
    _prefs.closedFolders.remove(path);
    final bookmark = picked['bookmark'];
    if (bookmark != null) await _prefs.setBookmark(path, bookmark);
    return path;
  }

  /// Remembers [path], which the person just picked or dropped. On iOS
  /// [pickFolder] has done so already.
  Future<void> remember(String path) async {
    if (!_isMacOS) return;
    _prefs.closedFolders.remove(path);
    final bookmark = await _ask<String>('createBookmark', path);
    if (bookmark != null) await _prefs.setBookmark(path, bookmark);
  }

  /// Regains access to [path] from an earlier run. Harmless when there is
  /// nothing to regain; opening the folder then reports the real problem.
  ///
  /// A folder that was renamed or moved since is followed: the settings name
  /// its new place from then on.
  Future<void> restore(String path) async {
    final bookmark = _prefs.bookmarkFor(path);
    if (bookmark == null) return;
    final found = await _ask<Map<Object?, Object?>>('startAccess', bookmark);
    if (found == null) return;

    var now = _onePath(found['path']! as String);
    // Deleted, as far as the person is concerned.
    if (p.split(now).any(const {'.Trash', '.Trashes'}.contains)) return;

    if (Directory(path).existsSync()) {
      // The name the person knows it by still works, as when that is a link.
      now = path;
    } else {
      await _prefs.moveFolder(path, now);
    }
    _prefs.closedFolders.remove(now);
    final renewed = found['bookmark'] as String?;
    if (renewed != null) await _prefs.setBookmark(now, renewed);
  }

  /// Regains access to every folder in the settings. Has to run before the
  /// first screen reads them, so that it only offers folders it can open.
  Future<void> restoreAll() async {
    if (!_isMacOS && !_isIOS) return;
    _prefs.closedFolders.addAll(_prefs.savedFolders);
    await restoreClosed();
  }

  /// Tries again for the folders in the settings that the app was not let into
  /// so far. Their drive may have been connected since.
  Future<void> restoreClosed() async {
    for (final path in _prefs.closedFolders.toList()) {
      await restore(path);
    }
  }

  /// Asks the native side. Null when it could not help.
  Future<T?> _ask<T>(String method, String argument) async {
    try {
      return await channel.invokeMethod<T>(method, argument);
    } on PlatformException catch (e) {
      debugPrint('$method failed: $e');
    } on MissingPluginException {
      // Running without the native side, as in tests.
    }
    return null;
  }

  /// The same name for a folder every time. iOS sometimes leaves out the
  /// `/private` that `/var` is a link to.
  static String _onePath(String path) =>
      path.startsWith('/var/') ? '/private$path' : path;

  /// Whether this platform has a file manager to show folders in.
  bool get canReveal =>
      _isMacOS || _isWindows || (!kIsWeb && Platform.isLinux);

  /// What the system calls that file manager, for button labels.
  String get fileManagerName {
    if (_isMacOS) return 'Finder';
    if (_isWindows) return 'Explorer';
    return 'file manager';
  }

  /// Opens [path] in the system file manager. Returns false if that failed.
  Future<bool> reveal(String path) async {
    if (_isMacOS) return await _ask<bool>('reveal', path) ?? false;
    // It has to stay open when the app quits.
    const mode = ProcessStartMode.detached;
    try {
      if (_isWindows) {
        // Explorer would take a comma in the path for the end of it, so it is
        // asked to show the folder that it starts in. It exits with 1 even
        // when it worked.
        await _start(
          'explorer.exe',
          const ['.'],
          workingDirectory: path,
          mode: mode,
        );
        return true;
      }
      if (Platform.isLinux) {
        await _start('xdg-open', [path], mode: mode);
        return true;
      }
    } catch (e) {
      debugPrint('Could not show $path: $e');
    }
    return false;
  }
}

final folderAccessProvider = Provider<FolderAccessService>(
  (ref) => FolderAccessService(ref.read(prefsServiceProvider)),
);
