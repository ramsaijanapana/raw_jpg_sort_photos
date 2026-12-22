import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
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

/// How many recently reviewed folders to remember.
const maxRecentFolders = 6;

/// Local settings: the folders last used and a few display choices. Nothing
/// here leaves the device.
class PrefsService {
  PrefsService(this._prefs);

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

  String? _ifExists(String? path) {
    if (path == null) return null;
    // Under the macOS sandbox a folder from an earlier run can look missing
    // until its bookmark is resolved, so a bookmark counts as existing.
    if (bookmarkFor(path) != null) return path;
    return Directory(path).existsSync() ? path : null;
  }

  // ---- macOS folder access -------------------------------------------------

  /// The security-scoped bookmark saved for [path], if any.
  String? bookmarkFor(String path) => _bookmarks[path];

  Future<void> setBookmark(String path, String bookmark) async {
    // Keep only folders that can still be offered, plus the new one.
    final wanted = {path, ..._recentCullDirs, ?lastCullDir, ?lastSortInput};
    final kept = {
      for (final MapEntry(:key, :value) in _bookmarks.entries)
        if (wanted.contains(key)) key: value,
      path: bookmark,
    };
    await _prefs.setString(_kBookmarks, jsonEncode(kept));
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
}

/// Provider for [PrefsService]. Must be overridden in [ProviderScope] after
/// [SharedPreferences.getInstance()] is awaited in main().
final prefsServiceProvider = Provider<PrefsService>((ref) {
  throw UnimplementedError(
    'prefsServiceProvider must be overridden with an initialized instance',
  );
});
