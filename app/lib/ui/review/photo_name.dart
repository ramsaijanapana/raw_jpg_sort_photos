import 'package:flutter/material.dart';

import '../theme.dart';

/// A photo's name on one line.
///
/// A name that is too long loses its middle and never its end, because the
/// number at the end is what tells two photos apart.
class PhotoName extends StatelessWidget {
  const PhotoName(this.name, {super.key, this.style = DataText.medium});

  final String name;
  final TextStyle style;

  /// Enough for the number and a few letters before it, as in `DSC04207`.
  static const _end = 8;

  @override
  Widget build(BuildContext context) {
    // Anything shorter fits everywhere names are shown.
    if (name.length <= _end + 4) {
      return Text(
        name,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    final split = name.length - _end;
    return Semantics(
      label: name,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              name.substring(0, split),
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(name.substring(split), style: style, maxLines: 1),
        ],
      ),
    );
  }
}
