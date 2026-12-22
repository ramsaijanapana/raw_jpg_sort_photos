import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'prefs_service.dart';

/// Keeps access to the folders a person picked, and shows folders in the
/// system file manager.
///
/// macOS only lets a sandboxed app back into a folder after a restart if it
/// saved a security-scoped bookmark while it still had access. Every other
/// platform needs nothing, so there these calls do nothing.
class FolderAccessService {
  FolderAccessService(this._prefs, {bool? isMacOS})
      : _isMacOS = isMacOS ?? (!kIsWeb && Platform.isMacOS);

  static const channel = MethodChannel('photo_sorter/folder_access');

  final PrefsService _prefs;
  final bool _isMacOS;

  /// Folders this run already has access to.
  final _open = <String>{};

  /// Remembers [path], which the person just picked or dropped.
  Future<void> remember(String path) async {
    if (!_isMacOS) return;
    _open.add(path);
    try {
      final bookmark =
          await channel.invokeMethod<String>('createBookmark', path);
      if (bookmark != null) await _prefs.setBookmark(path, bookmark);
    } on PlatformException catch (e) {
      debugPrint('Could not save access to $path: $e');
    } on MissingPluginException {
      // Running without the native side, as in tests.
    }
  }

  /// Regains access to [path] from an earlier run. Harmless when there is
  /// nothing to regain; opening the folder then reports the real problem.
  Future<void> restore(String path) async {
    if (!_isMacOS || _open.contains(path)) return;
    final bookmark = _prefs.bookmarkFor(path);
    if (bookmark == null) return;
    try {
      final granted =
          await channel.invokeMethod<bool>('startAccess', bookmark) ?? false;
      if (granted) _open.add(path);
    } on PlatformException catch (e) {
      debugPrint('Could not regain access to $path: $e');
    } on MissingPluginException {
      // Running without the native side, as in tests.
    }
  }

  /// Whether this platform has a file manager to show folders in.
  bool get canReveal =>
      _isMacOS || (!kIsWeb && (Platform.isWindows || Platform.isLinux));

  /// What the system calls that file manager, for button labels.
  String get fileManagerName {
    if (_isMacOS) return 'Finder';
    if (!kIsWeb && Platform.isWindows) return 'Explorer';
    return 'file manager';
  }

  /// Opens [path] in the system file manager. Returns false if that failed.
  Future<bool> reveal(String path) async {
    try {
      if (_isMacOS) {
        return await channel.invokeMethod<bool>('reveal', path) ?? false;
      }
      if (Platform.isWindows) {
        // Explorer exits with 1 even when it worked.
        await Process.start('explorer.exe', [path]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [path]);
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
