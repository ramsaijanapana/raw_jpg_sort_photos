import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// Gives the file at [from] the path [to], unless anything is there already.
///
/// The system looks and renames in one step. [File.rename] replaces what it
/// finds, so somebody has to look first, and what another program puts there
/// right after that is lost.
///
/// Returns false when nothing has changed: because the name is taken, because
/// the drive cannot do this, such as many memory cards on a Mac, or for any
/// other reason that keeps a file from being renamed.
Future<bool> renameIfFree(String from, String to) async {
  // The system knows nothing of the drives that tests make up.
  if (IOOverrides.current != null) return false;
  // In the background, because this waits until the drive is done.
  return Isolate.run(() => using((memory) => _rename(from, to, memory)));
}

bool _rename(String from, String to, Allocator memory) {
  if (Platform.isWindows) {
    final moveFile = DynamicLibrary.open('kernel32.dll').lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
        int Function(Pointer<Utf16>, Pointer<Utf16>, int)>('MoveFileExW');
    // Without MOVEFILE_REPLACE_EXISTING, it does not.
    const writeThrough = 0x8;
    return moveFile(
          from.toNativeUtf16(allocator: memory),
          to.toNativeUtf16(allocator: memory),
          writeThrough,
        ) !=
        0;
  }

  final system = DynamicLibrary.process();
  final fromPath = from.toNativeUtf8(allocator: memory);
  final toPath = to.toNativeUtf8(allocator: memory);
  if (Platform.isMacOS || Platform.isIOS) {
    final rename = system.lookupFunction<
        Int Function(Pointer<Utf8>, Pointer<Utf8>, UnsignedInt),
        int Function(Pointer<Utf8>, Pointer<Utf8>, int)>('renamex_np');
    const onlyIfFree = 0x4; // RENAME_EXCL
    return rename(fromPath, toPath, onlyIfFree) == 0;
  }
  // Android has it since version 11.
  if (!system.providesSymbol('renameat2')) return false;
  final rename = system.lookupFunction<
      Int Function(Int, Pointer<Utf8>, Int, Pointer<Utf8>, UnsignedInt),
      int Function(int, Pointer<Utf8>, int, Pointer<Utf8>, int)>('renameat2');
  const workingDirectory = -100; // AT_FDCWD
  const onlyIfFree = 0x1; // RENAME_NOREPLACE
  return rename(
        workingDirectory,
        fromPath,
        workingDirectory,
        toPath,
        onlyIfFree,
      ) ==
      0;
}
