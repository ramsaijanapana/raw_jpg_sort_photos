import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// Whether the file at [path] is there and may be changed. Not for Windows.
///
/// [File.open] is no way to find out. For writing, it makes a new file where
/// there is none, and somebody can move a photo away in the very moment before.
/// What they find in its place then is an empty one.
Future<bool> canWrite(String path) =>
    // In the background, because this waits for the drive.
    Isolate.run(() => using((memory) => _canWrite(path, memory)));

bool _canWrite(String path, Allocator memory) {
  final system = DynamicLibrary.process();
  final open = system.lookupFunction<Int Function(Pointer<Utf8>, Int),
      int Function(Pointer<Utf8>, int)>('open');
  final close =
      system.lookupFunction<Int Function(Int), int Function(int)>('close');
  const onlyToWrite = 0x1; // O_WRONLY
  final file = open(path.toNativeUtf8(allocator: memory), onlyToWrite);
  if (file < 0) return false;
  close(file);
  return true;
}
