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
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    bool fits(String candidate) {
      painter
        ..text = TextSpan(text: candidate, style: style)
        ..layout();
      return painter.width <= width;
    }

    try {
      if (fits(text)) return text;

      // The most characters that fit, with twice as many kept at the end.
      final characters = text.characters;
      String keeping(int count) =>
          '${characters.take(count ~/ 3)}…'
          '${characters.takeLast(count - count ~/ 3)}';
      var low = 0, high = characters.length - 1;
      while (low < high) {
        final middle = (low + high + 1) ~/ 2;
        if (fits(keeping(middle))) {
          low = middle;
        } else {
          high = middle - 1;
        }
      }
      return keeping(low);
    } finally {
      painter.dispose();
    }
  }
}
