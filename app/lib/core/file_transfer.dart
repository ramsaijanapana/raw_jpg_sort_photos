import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'can_write.dart';
import 'rename_if_free.dart';

/// Copies [source] to [target], a name nothing in that folder has.
///
/// The copy gets its name only once all of it is on the disk, so whatever
/// interrupts the work, a photo's name never stands for half a photo. When the
/// copy fails, nothing of it stays behind.
Future<void> copyFile(File source, String target) async {
  final copy = await UnnamedCopy.of(source, target);
  await copy.flush();
  await copy.giveName();
}

/// A complete copy that has yet to reach the disk and get its name.
///
/// The disk takes longer for that than copying does, so this lets the next
/// photo be copied in the meantime. When any of it fails, nothing of the copy
/// stays behind.
class UnnamedCopy {
  UnnamedCopy._(this._file, this.target, this._original);

  static Future<UnnamedCopy> of(
    File source,
    String target, {
    bool checkEveryByte = false,
  }) async {
    final copy = File(temporaryPath(p.dirname(target)));
    try {
      final original = await source.stat();
      if (await _isLeftToUs(source)) {
        await source.openRead().pipe(copy.openWrite());
      } else {
        await source.copy(copy.path);
      }
      // Some programs write a rating or edits right into a photo.
      if (await _hasChanged(source, original)) {
        throw FileSystemException(
          'The photo was changed while it was copied',
          source.path,
        );
      }
      if (await copy.length() != original.size ||
          checkEveryByte && !await sameContent(source, copy.path)) {
        throw FileSystemException(
          'The copy did not match the original',
          source.path,
        );
      }
      await _setDate(copy, original.modified);
      return UnnamedCopy._(copy, target, original);
    } catch (_) {
      await discardFile(copy);
      rethrow;
    }
  }

  final File _file;

  /// The path that it is to get.
  final String target;

  /// What the original was like when it was copied.
  final FileStat _original;

  /// Waits until all of it is on the disk.
  Future<void> flush() => _orDiscard(flushToDisk(_file.path, _original.size));

  /// Gives it its name, unless that is taken. This comes after [flush]: a
  /// photo's name must not stand for something that can still get lost.
  Future<void> giveName() => _orDiscard(_rename(_file, target));

  Future<void> discard() => discardFile(_file);

  Future<void> _orDiscard(Future<void> work) async {
    try {
      await work;
    } catch (_) {
      await discard();
      rethrow;
    }
  }
}

/// Moves [source] to [target], a name nothing in that folder has.
///
/// When something else turns out to have it, both files stay as they are.
Future<void> moveFile(File source, String target) async {
  try {
    await _rename(source, target);
  } on FileSystemException catch (e) {
    // Only for this one reason can copying do what renaming cannot. After any
    // other error, a copy would hide a problem and double the photo.
    if (_isOnOtherDrive(e)) return _moveToOtherDrive(source, target);
    if (_isNotPermitted(e) && await _isLocked(source)) {
      throw FileSystemException('The file is locked', source.path);
    }
    rethrow;
  }
}

/// Gives [file] the name [target], unless that is taken.
///
/// That it was free when somebody last looked is not enough: in a big folder
/// this can be minutes ago, and another program may have put a photo there
/// since.
Future<void> _rename(File file, String target) => retryWhileInUse(() async {
      if (await renameIfFree(file.path, target)) return;
      if (await isTaken(target)) throw FileSystemException(nameTaken, target);
      // Works on the drives that cannot do both in one step, and otherwise
      // says what is wrong.
      await file.rename(target);
    });

/// Whether anything has the name [path], be it a link that leads nowhere.
Future<bool> isTaken(String path) async =>
    await FileSystemEntity.type(path, followLinks: false) !=
    FileSystemEntityType.notFound;

/// Whether [folder] is there to be read, and has not gone with its drive.
Future<bool> isReachable(Directory folder) async {
  try {
    return await folder.exists();
  } on FileSystemException {
    return false;
  }
}

/// Why a file does not get a name that was still free a moment ago.
const nameTaken = 'Another file has taken its name';

/// Why a file cannot join those it belongs with.
const folderGone = 'The folder it belongs in is no longer there';

Future<void> _moveToOtherDrive(File source, String target) async {
  final copy = await UnnamedCopy.of(source, target, checkEveryByte: true);
  await copy.flush();
  await copy.giveName();
  // The copy is on the disk, but its name may not be. Losing power after the
  // original is deleted must not leave a photo that nobody can find.
  await flushToDisk(target, copy._original.size);
  // All this takes a while, in which another program may have saved something
  // into the photo that the copy does not have.
  if (await _hasChanged(source, copy._original)) {
    throw FileSystemException(
      'It was copied, but the original has changed since',
      source.path,
    );
  }
  try {
    await retryWhileInUse(source.delete);
  } on FileSystemException catch (e) {
    // Leave the copy: an original that seems impossible to delete may be gone
    // after all, for example when the answer of a network drive got lost.
    throw FileSystemException(
      e is PathAccessException && await _isLocked(source)
          ? 'It was copied, but the original is locked'
          : 'It was copied, but the original can’t be deleted',
      source.path,
    );
  }
}

/// Whether the system makes no good copy of [photo], so that the app has to.
///
/// Protecting a photo in the camera locks it for macOS, just as the Finder
/// can, and there every copy is locked as well. Such a copy could not be given
/// its name, or be deleted. Windows fails to copy what a link leads to.
Future<bool> _isLeftToUs(File photo) async => Platform.isWindows
    ? FileSystemEntity.isLink(photo.path)
    : (Platform.isMacOS || Platform.isIOS) && await _isLocked(photo);

/// Whether [file] is there, but may not be changed.
Future<bool> _isLocked(File file) async {
  if (!await file.exists()) return false;
  if (!Platform.isWindows) return !await canWrite(file.path);
  try {
    // Changes nothing, but fails when nothing may be changed.
    await (await file.open(mode: FileMode.append)).close();
    return false;
  } on FileSystemException {
    return true;
  }
}

/// Whether [file] is no longer what it was [before], as far as its size and
/// date can tell.
Future<bool> _hasChanged(File file, FileStat before) async {
  final now = await file.stat();
  return now.size != before.size || now.modified != before.modified;
}

/// Gives [copy] the date of the original, where the system does not do that by
/// itself.
Future<void> _setDate(File copy, DateTime modified) async {
  try {
    if (await copy.lastModified() != modified) {
      await copy.setLastModified(modified);
    }
  } on FileSystemException {
    // A photo with the wrong date is better than no copy of it. Some drives
    // cannot store a date, and some cameras write an impossible one.
  }
}

/// Deletes [file], which is not needed any more, if that is possible.
Future<void> discardFile(File file) async {
  try {
    await retryWhileInUse(file.delete);
  } on FileSystemException {
    // Never created, or on a drive that is gone.
  }
}

/// Does [work], and tries again for about a second if that fails because
/// somebody has the file open.
///
/// On Windows, nobody can rename, replace or delete a file then, and a virus
/// scanner, OneDrive or this app's own Review often has a photo open for a
/// moment.
///
/// Replacing a file that is open looks like a lack of rights. [orDenied] waits
/// in that case, too. That is not for photos: a folder can hold thousands that
/// really may not be moved.
Future<T> retryWhileInUse<T>(
  Future<T> Function() work, {
  bool orDenied = false,
}) async {
  for (final pause in const [20, 40, 80, 160, 320, 640]) {
    try {
      return await work();
    } on FileSystemException catch (e) {
      if (!_isInUse(e) && !(orDenied && _isDenied(e))) rethrow;
    }
    await Future<void>.delayed(Duration(milliseconds: pause));
  }
  return work();
}

/// Waits until all [size] bytes of the file at [path] are on the disk.
///
/// A system keeps what it writes in memory for a while. Until then, a photo is
/// lost when the power fails or somebody pulls out the drive.
Future<void> flushToDisk(String path, int size) async {
  final RandomAccessFile file;
  try {
    // Windows only flushes through a handle that may write; everywhere else
    // reading is enough and also works for write-protected photos.
    file = await File(path)
        .open(mode: Platform.isWindows ? FileMode.append : FileMode.read);
  } on PathAccessException {
    return;
  }
  try {
    // On Windows, opening a file that has vanished brings it back, but empty.
    if (await file.length() != size) {
      throw FileSystemException('The copy did not match the original', path);
    }
    await file.flush();
  } on FileSystemException catch (e) {
    if (!_cannotFlush(e)) rethrow;
  } finally {
    await file.close();
  }
}

/// A name in [folder] for a file that is still being written.
///
/// Hidden, and without a photo's extension, so that no program mistakes it
/// for a photo. Short, because the real name may be as long as names can get.
///
/// When the app is killed, such a file stays behind for good. It is never the
/// only copy of a photo, and nothing tells it for certain from one that another
/// computer is writing to the same drive right now.
String temporaryPath(String folder) =>
    p.join(folder, '.photo-sorter-$_run-${_temporaryFiles++}.tmp');

/// Tells the files of this run from those of another one on the same folder.
final String _run = Random().nextInt(1 << 32).toRadixString(36);
int _temporaryFiles = 0;

// ---------------------------------------------------------------------------
// Comparing
// ---------------------------------------------------------------------------

/// Both files can be on one spinning disk, which has to go back and forth
/// between them for every block.
const _blockSize = 1024 * 1024;

/// Whether [ours] and the file at [theirs] are the same, down to the last byte.
///
/// People empty their card because the app says that a photo is there already.
/// Size and date do not prove that: a copy that was damaged on the way has
/// both, and so can a photo that was edited.
///
/// A file at [theirs] that cannot be read is not the same, and neither is a
/// link, which is worth nothing without the file it leads to. Throws a
/// [FileSystemException] when [ours] cannot be read.
Future<bool> sameContent(File ours, String theirs) {
  final path = ours.path;
  // In the background, so that comparing never holds up the screen.
  return Isolate.run(() => _sameContent(path, theirs));
}

bool _sameContent(String ours, String theirs) {
  final open = <RandomAccessFile>[];
  try {
    final a = File(ours).openSync();
    open.add(a);
    if (FileSystemEntity.identicalSync(ours, theirs)) return true;
    if (FileSystemEntity.isLinkSync(theirs)) return false;
    final b = File(theirs).openSync();
    open.add(b);

    final size = a.lengthSync();
    if (b.lengthSync() != size) return false;
    // Compared eight bytes at a time, which is much faster than one by one.
    final wordsA = Uint64List(_blockSize ~/ 8);
    final wordsB = Uint64List(_blockSize ~/ 8);
    final blockA = Uint8List.view(wordsA.buffer);
    final blockB = Uint8List.view(wordsB.buffer);
    for (var done = 0; done < size;) {
      final length = a.readIntoSync(blockA);
      if (length == 0 || b.readIntoSync(blockB) != length) return false;
      // The last word can reach beyond the end of the files. What is there is
      // left from the block before, and the same in both.
      final words = (length + 7) ~/ 8;
      for (var i = 0; i < words; i++) {
        if (wordsA[i] != wordsB[i]) return false;
      }
      done += length;
    }
    return true;
  } on FileSystemException catch (e) {
    if (e.path == ours) rethrow;
    return false;
  } finally {
    for (final file in open) {
      file.closeSync();
    }
  }
}

// ---------------------------------------------------------------------------
// Explaining
// ---------------------------------------------------------------------------

/// `ERROR_NOT_SAME_DEVICE` on Windows, `EXDEV` elsewhere.
bool _isOnOtherDrive(FileSystemException error) =>
    error.osError?.errorCode == (Platform.isWindows ? 17 : 18);

/// `ERROR_DISK_FULL` and `ERROR_HANDLE_DISK_FULL` on Windows, `ENOSPC`
/// elsewhere.
bool isDiskFull(FileSystemException error) =>
    (Platform.isWindows ? const {112, 39} : const {28})
        .contains(error.osError?.errorCode);

/// `ERROR_SHARING_VIOLATION` and `ERROR_LOCK_VIOLATION`, which only Windows
/// has.
bool _isInUse(FileSystemException error) =>
    Platform.isWindows && const {32, 33}.contains(error.osError?.errorCode);

/// `ERROR_ACCESS_DENIED`, which only Windows has.
bool _isDenied(FileSystemException error) =>
    Platform.isWindows && error.osError?.errorCode == 5;

/// `ERROR_WRITE_PROTECT` on Windows, `EROFS` elsewhere.
bool _isWriteProtected(FileSystemException error) =>
    error.osError?.errorCode == (Platform.isWindows ? 19 : 30);

/// `EPERM`. A folder without write permission gives another error.
bool _isNotPermitted(FileSystemException error) =>
    !Platform.isWindows && error.osError?.errorCode == 1;

/// Some drives have no way to flush a file, which says nothing about what was
/// written.
bool _cannotFlush(FileSystemException error) {
  final codes = switch (Platform.operatingSystem) {
    // `ERROR_INVALID_FUNCTION` and `ERROR_NOT_SUPPORTED`.
    'windows' => const {1, 50},
    // `EINVAL`, `ENOTSUP`, `EOPNOTSUPP` and `ENOSYS`.
    'macos' || 'ios' => const {22, 45, 102, 78},
    _ => const {22, 95, 38},
  };
  return codes.contains(error.osError?.errorCode);
}

/// Why [error] kept [file] from being copied or moved, in a few words that a
/// person can act on.
Future<String> explainFailure(File file, FileSystemException error) async {
  // The system rarely says which side went wrong, so look at the photo first.
  try {
    await (await file.open()).close();
  } on PathNotFoundException {
    return 'The file is no longer there';
  } on FileSystemException catch (e) {
    return _isInUse(e)
        ? 'Another app is using the file'
        : 'The file can’t be read';
  }
  // Without a system error, the message is one of ours.
  final systemError = error.osError;
  if (systemError == null) return error.message;
  if (isDiskFull(error)) return 'The disk is full';
  if (_isInUse(error)) return 'Another app is using the file';
  if (error is PathAccessException || _isWriteProtected(error)) {
    return 'This folder can’t be written to';
  }
  if (error is PathNotFoundException) return folderGone;
  return systemError.message;
}
