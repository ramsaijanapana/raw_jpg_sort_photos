import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _kLastCullDir = 'lastCullDir';
const _kLastSortInput = 'lastSortInput';
const _kShowExif = 'showExif';
const _kRecentCullDirs = 'recentCullDirs';
const _kSortSidecars = 'sortSidecars';
const _kSortKeepBoth = 'sortKeepBoth';
const _kExportJpgs = 'exportJpgs';
const _kExportSidecars = 'exportSidecars';
const _kContactSheet = 'contactSheet';
const _kBookmarks = 'folderBookmarks';
const _kWindowFrame = 'windowFrame';
const _kWindowMaximized = 'windowMaximized';

/// How many recently reviewed folders to remember.
const maxRecentFolders = 6;

/// Local settings: the folders last used, a few display choices and where the
/// window was. Nothing here leaves the device.
class PrefsService {
  PrefsService(this._prefs);

  /// Opens the saved settings.
  ///
  /// A settings file that cannot be read, for example because the disk was
  /// full when it was written, must not keep the app from starting. It is set
  /// aside and the settings start afresh. [load] and [file] are for tests.
  static Future<PrefsService> open({
    Future<SharedPreferences> Function() load = SharedPreferences.getInstance,
    File? file,
  }) async {
    try {
      return PrefsService(await load());
    } catch (e) {
      debugPrint('Could not read the settings: $e');
    }
    try {
      file ??= _settingsFile();
      await file?.rename('${file.path}.damaged');
      return PrefsService(await load());
    } catch (e) {
      debugPrint('Could not start new settings: $e');
    }
    // Settings that last until the app quits are better than no app. The
    // package offers them under this name only.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    return PrefsService(await SharedPreferences.getInstance());
  }

  /// The file that `shared_preferences` keeps on Linux and Windows. The other
  /// systems store settings themselves and deal with damage themselves.
  static File? _settingsFile() {
    final env = Platform.environment;
    final folder = switch (Platform.operatingSystem) {
      'linux' => p.join(
          env['XDG_DATA_HOME'] ?? p.join(env['HOME']!, '.local', 'share'),
          'com.photosorter.photo_sorter',
        ),
      // CompanyName and ProductName in Runner.rc.
      'windows' => p.join(env['APPDATA']!, 'com.photosorter', 'photo_sorter'),
      _ => null,
    };
    return folder == null
        ? null
        : File(p.join(folder, 'shared_preferences.json'));
  }

  final SharedPreferences _prefs;

  // ---- Folders -------------------------------------------------------------

  String? get lastCullDir => _prefs.getString(_kLastCullDir);
  String? get lastSortInput => _prefs.getString(_kLastSortInput);

  /// Remembers [path] as the folder to resume and puts it first among the
  /// recent ones.
  Future<void> setLastCullDir(String path) async {
    await _prefs.setString(_kLastCullDir, path);
    final recent = [path, ..._recentCullDirs.where((p) => p != path)];
    await _prefs.setStringList(
      _kRecentCullDirs,
      recent.take(maxRecentFolders).toList(),
    );
  }

  Future<void> setLastSortInput(String path) =>
      _prefs.setString(_kLastSortInput, path);

  /// Returns lastCullDir only if the directory still exists on disk.
  String? get lastCullDirIfExists => _ifExists(lastCullDir);

  /// Returns lastSortInput only if the directory still exists on disk.
  String? get lastSortInputIfExists => _ifExists(lastSortInput);

  /// Recently reviewed folders that still exist, newest first.
  List<String> get recentCullDirs => [
        for (final path in _recentCullDirs)
          if (_ifExists(path) != null) path,
      ];

  List<String> get _recentCullDirs =>
      _prefs.getStringList(_kRecentCullDirs) ??
      [?lastCullDir];

  String? _ifExists(String? path) =>
      path != null &&
              !closedFolders.contains(path) &&
              Directory(path).existsSync()
          ? path
          : null;

  /// Every folder that may be offered again, whether or not it is there now.
  Set<String> get savedFolders =>
      {..._recentCullDirs, ?lastCullDir, ?lastSortInput};

  // ---- Folder access on macOS and iOS --------------------------------------

  /// Saved folders that the system does not let the app into at the moment,
  /// for example because their drive is not connected. They stay saved but are
  /// not offered. [FolderAccessService] keeps this up to date.
  final closedFolders = <String>{};

  /// The bookmark that opens [path] again in a later run, if any.
  String? bookmarkFor(String path) => _bookmarks[path];

  Future<void> setBookmark(String path, String bookmark) async {
    // Keep only folders that can still be offered, plus the new one.
    final wanted = {path, ...savedFolders};
    final kept = {
      for (final MapEntry(:key, :value) in _bookmarks.entries)
        if (wanted.contains(key)) key: value,
      path: bookmark,
    };
    await _prefs.setString(_kBookmarks, jsonEncode(kept));
  }

  /// Notes that the folder [from] is now at [to].
  Future<void> moveFolder(String from, String to) async {
    String moved(String path) => path == from ? to : path;
    final recent = {for (final path in _recentCullDirs) moved(path)};
    final bookmarks = {
      for (final MapEntry(:key, :value) in _bookmarks.entries)
        moved(key): value,
    };
    if (lastCullDir == from) await _prefs.setString(_kLastCullDir, to);
    if (lastSortInput == from) await _prefs.setString(_kLastSortInput, to);
    await _prefs.setStringList(_kRecentCullDirs, recent.toList());
    await _prefs.setString(_kBookmarks, jsonEncode(bookmarks));
  }

  Map<String, String> get _bookmarks {
    final text = _prefs.getString(_kBookmarks);
    if (text == null) return const {};
    try {
      return Map<String, String>.from(jsonDecode(text) as Map);
    } catch (_) {
      return const {};
    }
  }

  // ---- Choices -------------------------------------------------------------

  bool get showExif => _prefs.getBool(_kShowExif) ?? true;
  Future<void> setShowExif(bool value) => _prefs.setBool(_kShowExif, value);

  /// Whether sorting takes XMP sidecars along with their photos.
  bool get sortSidecars => _prefs.getBool(_kSortSidecars) ?? true;
  Future<void> setSortSidecars(bool value) =>
      _prefs.setBool(_kSortSidecars, value);

  /// Whether sorting keeps both photos when a name is already taken.
  bool get sortKeepBoth => _prefs.getBool(_kSortKeepBoth) ?? false;
  Future<void> setSortKeepBoth(bool value) =>
      _prefs.setBool(_kSortKeepBoth, value);

  bool get exportJpgs => _prefs.getBool(_kExportJpgs) ?? true;
  Future<void> setExportJpgs(bool value) => _prefs.setBool(_kExportJpgs, value);

  bool get exportSidecars => _prefs.getBool(_kExportSidecars) ?? true;
  Future<void> setExportSidecars(bool value) =>
      _prefs.setBool(_kExportSidecars, value);

  /// Whether Review opens on the contact sheet rather than a single photo.
  bool get contactSheet => _prefs.getBool(_kContactSheet) ?? false;
  Future<void> setContactSheet(bool value) =>
      _prefs.setBool(_kContactSheet, value);

  // ---- The window on Windows and Linux -------------------------------------

  /// Where the window was when it was last neither maximized nor minimized.
  Rect? get windowFrame {
    final sides =
        _prefs.getStringList(_kWindowFrame)?.map(double.tryParse).toList();
    return switch (sides) {
      [final double x, final double y, final double w, final double h] =>
        Rect.fromLTWH(x, y, w, h),
      _ => null,
    };
  }

  Future<void> setWindowFrame(Rect frame) => _prefs.setStringList(
        _kWindowFrame,
        [
          for (final n in [frame.left, frame.top, frame.width, frame.height])
            '$n',
        ],
      );

  bool get windowMaximized => _prefs.getBool(_kWindowMaximized) ?? false;
  Future<void> setWindowMaximized(bool value) =>
      _prefs.setBool(_kWindowMaximized, value);
}

/// Provider for [PrefsService]. Must be overridden in [ProviderScope] with what
/// [PrefsService.open] returns in main().
final prefsServiceProvider = Provider<PrefsService>((ref) {
  throw UnimplementedError(
    'prefsServiceProvider must be overridden with an initialized instance',
  );
});
