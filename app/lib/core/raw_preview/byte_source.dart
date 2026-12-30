import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Where a piece of data sits in a file.
typedef ByteRange = ({int offset, int length});

/// The bytes of a photo, read a piece at a time.
///
/// Every offset and length in a photo comes from the photo itself, so any of
/// them can be wrong. A read that would leave the file answers null instead of
/// throwing; only a file that cannot be read at all throws.
abstract class ByteSource {
  int get length;

  /// The [count] bytes at [offset], or null unless all of them exist.
  Uint8List? read(int offset, int count);
}

/// Bytes that are already in memory.
class MemorySource implements ByteSource {
  const MemorySource(this._bytes);

  final Uint8List _bytes;

  @override
  int get length => _bytes.length;

  @override
  Uint8List? read(int offset, int count) {
    if (offset < 0 || count < 0 || offset > length - count) return null;
    return Uint8List.sublistView(_bytes, offset, offset + count);
  }
}

/// A file on disk, fetched in blocks as they are needed.
///
/// Blocks the calling isolate while it reads, so keep it off the UI thread.
class FileSource implements ByteSource {
  FileSource(this._file) : length = _file.lengthSync();

  /// Directories and headers are read a few bytes at a time but sit close
  /// together, so one block answers many reads.
  static const _blockSize = 16 * 1024;

  static const _maxBlocks = 64;

  final RandomAccessFile _file;
  final _blocks = <int, Uint8List>{};

  @override
  final int length;

  @override
  Uint8List? read(int offset, int count) {
    if (offset < 0 || count < 0 || offset > length - count) return null;
    if (count > _blockSize) return _fetch(offset, count);

    final block = _block(offset ~/ _blockSize);
    final start = offset % _blockSize;
    if (start + count <= block.length) {
      return Uint8List.sublistView(block, start, start + count);
    }
    final head = Uint8List.sublistView(block, start);
    return Uint8List(count)
      ..setAll(0, head)
      ..setRange(head.length, count, _block(offset ~/ _blockSize + 1));
  }

  Uint8List _block(int index) {
    final cached = _blocks[index];
    if (cached != null) return cached;
    if (_blocks.length == _maxBlocks) _blocks.clear();
    final start = index * _blockSize;
    return _blocks[index] = _fetch(start, min(_blockSize, length - start));
  }

  Uint8List _fetch(int offset, int count) {
    _file.setPositionSync(offset);
    final bytes = _file.readSync(count);
    if (bytes.length < count) {
      throw FileSystemException(
        'The file got shorter while reading',
        _file.path,
      );
    }
    return bytes;
  }
}
