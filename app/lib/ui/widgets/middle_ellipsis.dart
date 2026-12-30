import 'package:flutter/material.dart';

/// One line of text that gives up its middle when it does not fit.
///
/// Made for file and folder names, whose end is what tells one from the next:
/// `DSC04207.ARW` and `DSC04208.ARW`, cut at the end, would read the same.
/// The full text stays available as a tooltip and to screen readers.
class MiddleEllipsis extends StatelessWidget {
  const MiddleEllipsis(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final shown = _shorten(context, constraints.maxWidth);
        final line = Text(
          shown,
          style: style,
          maxLines: 1,
          softWrap: false,
          semanticsLabel: text,
        );
        if (shown == text) return line;
        return Tooltip(message: text, excludeFromSemantics: true, child: line);
      },
    );
  }

  String _shorten(BuildContext context, double width) {
    var style = DefaultTextStyle.of(context).style.merge(this.style);
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    TextPainter layOut(String text) => TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
    double widthOf(String text) {
      final painter = layOut(text);
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final whole = layOut(text);
    try {
      if (whole.width <= width) return text;

      final characters = text.characters.toList();
      final offsets = [0];
      for (final character in characters) {
        offsets.add(offsets.last + character.length);
      }
      // Read off the whole text. To lay out every candidate instead takes
      // long enough to be felt while a sheet full of names scrolls.
      double widthBetween(int from, int to) => whole
          .getBoxesForSelection(
            TextSelection(baseOffset: offsets[from], extentOffset: offsets[to]),
          )
          .fold(0, (sum, box) => sum + box.right - box.left);

      // Twice as many characters are kept at the end as at the start.
      final length = characters.length;
      String keeping(int count) => [
            ...characters.take(count ~/ 3),
            '…',
            ...characters.skip(length - count + count ~/ 3),
          ].join();
      final room = width - widthOf('…');
      bool fits(int count) =>
          widthBetween(0, count ~/ 3) +
              widthBetween(length - count + count ~/ 3, length) <=
          room;

      var low = 0, high = length - 1;
      while (low < high) {
        final middle = (low + high + 1) ~/ 2;
        if (fits(middle)) {
          low = middle;
        } else {
          high = middle - 1;
        }
      }
      // Next to the ellipsis a letter can take up a little more than before.
      while (low > 0 && widthOf(keeping(low)) > width) {
        low--;
      }
      return keeping(low);
    } finally {
      whole.dispose();
    }
  }
}
