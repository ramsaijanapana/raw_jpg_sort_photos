import 'dart:math';
import 'dart:typed_data';

import 'byte_source.dart';

/// A named piece of a CR3 file. Like MP4 files, those are made of boxes, some
/// of which hold a list of smaller boxes.
class Box {
  const Box._(this._source, this.type, this.offset, this._end);

  /// All of [source], as the box around its outermost boxes.
  Box.file(ByteSource source) : this._(source, '', 0, source.length);

  /// More than any box of a CR3 holds. A damaged one can seem to hold millions.
  static const _maxChildren = 256;

  final ByteSource _source;

  /// Four letters, or the hexadecimal id of a box that is a maker's own.
  final String type;

  /// Where the contents begin, past the name and size.
  final int offset;
  final int _end;

  /// The number in the four bytes at [at] in the contents, or null.
  int? uint32(int at) => _numberAt(offset + at, 4)?.getUint32(0);

  /// The number in the eight bytes at [at] in the contents, or null.
  int? uint64(int at) => _numberAt(offset + at, 8)?.getInt64(0);

  ByteData? _numberAt(int offset, int size) {
    final bytes = _source.read(offset, size);
    return bytes == null ? null : ByteData.sublistView(bytes);
  }

  /// The first box under the names in [path], each inside the one before, or
  /// null. The outermost one is looked for after [skip] bytes of contents.
  Box? find(List<String> path, {int skip = 0}) {
    Box? found;
    for (final child in _children(skip)) {
      if (child.type != path.first) continue;
      found = child;
      break;
    }
    return found == null || path.length == 1
        ? found
        : found.find(path.sublist(1));
  }

  /// The boxes inside this one, up to the first that makes no sense.
  Iterable<Box> _children(int skip) sync* {
    var start = offset + skip;
    for (var i = 0; i < _maxChildren; i++) {
      var size = _numberAt(start, 4)?.getUint32(0);
      final name = _source.read(start + 4, 4);
      if (size == null || name == null) return;
      var type = String.fromCharCodes(name);
      var contents = start + 8;

      if (size == 0) {
        size = _end - start; // The last box may leave its size open.
      } else if (size == 1) {
        size = _numberAt(contents, 8)?.getInt64(0);
        contents += 8;
      }
      if (type == 'uuid') {
        final id = _source.read(contents, 16);
        if (id == null) return;
        type = [
          for (final byte in id) byte.toRadixString(16).padLeft(2, '0'),
        ].join();
        contents += 16;
      }
      if (size == null) return;
      // The end of a file can be missing, and with it part of its last box.
      size = min(size, _end - start);
      if (size < contents - start) return;
      yield Box._(_source, type, contents, start + size);
      start += size;
    }
  }
}
