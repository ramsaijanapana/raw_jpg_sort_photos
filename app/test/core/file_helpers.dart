import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A folder for one test, gone again when the test ends.
Directory tempFolder([Directory? parent]) {
  final dir = (parent ?? Directory.systemTemp).createTempSync('photo_test_');
  addTearDown(() => _delete(dir));
  return dir;
}

Future<void> _delete(Directory dir) async {
  for (var tries = 1; dir.existsSync(); tries++) {
    try {
      return dir.deleteSync(recursive: true);
    } on FileSystemException {
      // On Windows, a virus scanner can have one of the files open.
      if (!Platform.isWindows || tries == 30) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// Writes [content] to [name] inside [folder], creating subfolders as needed.
File put(Directory folder, String name, [String? content]) {
  final file = File(p.joinAll([folder.path, ...name.split('/')]));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content ?? 'content of $name');
  return file;
}

/// Opens [file] the way another program does that has a look at it, for a fifth
/// of a second. Completes when it is closed again.
///
/// On Windows, nobody can rename, replace or delete it before that.
Future<void> holdOpen(File file) {
  final open = file.openSync();
  return Future.delayed(const Duration(milliseconds: 200), open.close);
}

/// Why a test cannot play a drive that is unplugged by renaming the folder that
/// is copied to, or null where it can.
final cannotRenameWhileCopying = Platform.isWindows
    ? 'Windows does not rename a folder with a file in it that is open'
    : null;

/// Every file and link below [folder] with its content, by relative path.
///
/// Links are listed as `-> target`, so that a link that was followed, copied
/// or broken shows up as a difference.
Map<String, String> treeOf(Directory folder) => {
      for (final entity in folder.listSync(recursive: true, followLinks: false))
        if (entity is! Directory)
          _withSlashes(p.relative(entity.path, from: folder.path)):
              entity is Link
                  ? '-> ${_withSlashes(entity.targetSync())}'
                  : (entity as File).readAsStringSync(),
    };

String _withSlashes(String path) => path.replaceAll(p.separator, '/');

/// Whether [folder] is on a drive that takes `a` and `A` for the same name.
bool ignoresCase(Directory folder) {
  final probe = File(p.join(folder.path, 'probe'))..createSync();
  final found = File(p.join(folder.path, 'PROBE')).existsSync();
  probe.deleteSync();
  return found;
}

/// Creates a link, or skips the test where the system does not allow that.
Link? linkOrSkip(String path, String target) {
  try {
    // On Windows, a link with a slash in it leads nowhere.
    return Link(path)..createSync(target.replaceAll('/', p.separator));
  } on FileSystemException {
    markTestSkipped('This system does not let the test create links');
    return null;
  }
}

/// A folder on another drive than the system's temporary folder, or null.
Directory? folderOnOtherDrive() {
  final other = Directory('/dev/shm');
  if (!other.existsSync()) return null;
  final probe = File(p.join(tempFolder().path, 'probe'))..createSync();
  final there = tempFolder(other);
  try {
    probe.renameSync(p.join(there.path, 'probe'));
    return null;
  } on FileSystemException {
    return there;
  }
}

/// A disk of its own with room for [kilobytes], or null where the test may
/// not mount one.
Directory? smallDisk(int kilobytes) {
  if (!Platform.isLinux) return null;
  final dir = Directory.systemTemp.createTempSync('small_disk_');
  final mounted = Process.runSync(
    'mount',
    ['-t', 'tmpfs', '-o', 'size=${kilobytes}k', 'tmpfs', dir.path],
  );
  addTearDown(() {
    if (mounted.exitCode == 0) Process.runSync('umount', [dir.path]);
    dir.deleteSync(recursive: true);
  });
  return mounted.exitCode == 0 ? dir : null;
}

/// Makes [folder] refuse new files, or returns false where that has no effect.
///
/// Permissions do not hold back the root user, so this falls back to the
/// immutable attribute, which does.
bool makeReadOnly(Directory folder) {
  if (Platform.isWindows) return false;
  bool refusesFiles() {
    try {
      File(p.join(folder.path, 'probe'))
        ..createSync()
        ..deleteSync();
      return false;
    } on FileSystemException {
      return true;
    }
  }

  Process.runSync('chmod', ['555', folder.path]);
  addTearDown(() => Process.runSync('chmod', ['755', folder.path]));
  if (refusesFiles()) return true;
  if (!Platform.isLinux) return false;
  Process.runSync('chattr', ['+i', folder.path]);
  addTearDown(() => Process.runSync('chattr', ['-i', folder.path]));
  return refusesFiles();
}

/// Protects [file] from any change, as the button in a camera and the Finder
/// do, or skips the test where that is not possible.
bool lockOrSkip(File file) {
  if (_setLock(file, true)) {
    addTearDown(() => unlock(file));
    return true;
  }
  markTestSkipped('This system does not let the test lock files');
  return false;
}

/// Takes back what [lockOrSkip] did.
void unlock(File file) => _setLock(file, false);

bool _setLock(File file, bool locked) {
  final (command, on, off) =
      Platform.isMacOS ? ('chflags', 'uchg', 'nouchg') : ('chattr', '+i', '-i');
  try {
    final result = Process.runSync(command, [locked ? on : off, file.path]);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}
