import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/cull_controller.dart';
import '../theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/key_cap.dart';

/// Everything a key can do on the Review screen.
enum ReviewAction {
  previous,
  next,
  rowUp,
  rowDown,
  first,
  last,
  keep,
  skip,
  clear,
  undo,
  open,
  zoom,
  holdZoom,
  switchFile,
  exposure,
  switchLayout,
  help,
}

/// One way to press a shortcut: how to draw it and what to listen for.
class ReviewKey {
  const ReviewKey(this.caps, this.activators);

  final List<KeyCap> caps;
  final List<ShortcutActivator> activators;

  bool accepts(KeyEvent event) => activators
      .any((activator) => activator.accepts(event, HardwareKeyboard.instance));
}

class ReviewShortcut {
  const ReviewShortcut(
    this.action,
    this.label,
    this.keys, {
    this.repeats = false,
  });

  final ReviewAction action;
  final String label;
  final List<ReviewKey> keys;

  /// Whether holding the key down does it over and over. Only true for moving
  /// around: holding down Keep would decide on photos nobody has looked at.
  final bool repeats;
}

const _enterKeys = [LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter];

ReviewKey _letter(String label, LogicalKeyboardKey key) =>
    ReviewKey([KeyCap(label)], [SingleActivator(key)]);

ReviewKey _arrow(IconData icon, String name, LogicalKeyboardKey key) =>
    ReviewKey(
      [KeyCap.icon(icon, semanticLabel: name)],
      [SingleActivator(key)],
    );

/// The shortcuts that work in [layout], by what they are for. Both the keyboard
/// and the help dialog go by this list, so that they can't disagree.
Map<String, List<ReviewShortcut>> reviewShortcuts(ReviewLayout layout) {
  final left = _arrow(
    Icons.arrow_back,
    'Left arrow',
    LogicalKeyboardKey.arrowLeft,
  );
  final right = _arrow(
    Icons.arrow_forward,
    'Right arrow',
    LogicalKeyboardKey.arrowRight,
  );
  final up = _arrow(
    Icons.arrow_upward,
    'Up arrow',
    LogicalKeyboardKey.arrowUp,
  );
  final down = _arrow(
    Icons.arrow_downward,
    'Down arrow',
    LogicalKeyboardKey.arrowDown,
  );
  final command = switch (defaultTargetPlatform) {
    TargetPlatform.macOS || TargetPlatform.iOS => 'Cmd',
    _ => 'Ctrl',
  };
  final single = layout == ReviewLayout.single;

  return {
    'Decide': [
      ReviewShortcut(ReviewAction.keep, 'Keep', [
        if (single) up,
        _letter('K', LogicalKeyboardKey.keyK),
        _letter('P', LogicalKeyboardKey.keyP),
      ]),
      ReviewShortcut(ReviewAction.skip, 'Skip', [
        if (single) down,
        _letter('X', LogicalKeyboardKey.keyX),
      ]),
      ReviewShortcut(
        ReviewAction.clear,
        'Clear the decision',
        [_letter('U', LogicalKeyboardKey.keyU)],
      ),
      ReviewShortcut(ReviewAction.undo, 'Undo the last decision', [
        _letter('Z', LogicalKeyboardKey.keyZ),
        ReviewKey([
          KeyCap(command),
          const KeyCap('Z'),
        ], const [
          SingleActivator(LogicalKeyboardKey.keyZ, control: true),
          SingleActivator(LogicalKeyboardKey.keyZ, meta: true),
        ]),
      ]),
    ],
    'Move': [
      ReviewShortcut(
        ReviewAction.previous,
        'Previous photo',
        [left],
        repeats: true,
      ),
      ReviewShortcut(ReviewAction.next, 'Next photo', [right], repeats: true),
      if (!single) ...[
        ReviewShortcut(ReviewAction.rowUp, 'Row above', [up], repeats: true),
        ReviewShortcut(
          ReviewAction.rowDown,
          'Row below',
          [down],
          repeats: true,
        ),
      ],
      ReviewShortcut(
        ReviewAction.first,
        'First photo',
        [_letter('Home', LogicalKeyboardKey.home)],
      ),
      ReviewShortcut(
        ReviewAction.last,
        'Last photo',
        [_letter('End', LogicalKeyboardKey.end)],
      ),
    ],
    'Look': [
      if (single) ...[
        ReviewShortcut(
          ReviewAction.zoom,
          'Zoom to 100% and back',
          [_letter('Space', LogicalKeyboardKey.space)],
        ),
        ReviewShortcut(
          ReviewAction.holdZoom,
          'Hold the zoom for the next photos',
          [_letter('L', LogicalKeyboardKey.keyL)],
        ),
        ReviewShortcut(
          ReviewAction.switchFile,
          'Show the JPG or the RAW',
          [_letter('R', LogicalKeyboardKey.keyR)],
        ),
      ] else
        ReviewShortcut(ReviewAction.open, 'Open the photo', [
          _letter('Space', LogicalKeyboardKey.space),
          ReviewKey(
            const [KeyCap('Enter')],
            [for (final key in _enterKeys) SingleActivator(key)],
          ),
        ]),
      ReviewShortcut(
        ReviewAction.switchLayout,
        single ? 'Contact sheet' : 'One photo',
        [
          _letter('G', LogicalKeyboardKey.keyG),
          if (single) _letter('Esc', LogicalKeyboardKey.escape),
        ],
      ),
      ReviewShortcut(
        ReviewAction.exposure,
        'Show or hide the exposure',
        [_letter('I', LogicalKeyboardKey.keyI)],
      ),
      const ReviewShortcut(ReviewAction.help, 'Keyboard shortcuts', [
        ReviewKey([
          KeyCap('?'),
        ], [
          CharacterActivator('?'),
          SingleActivator(LogicalKeyboardKey.slash, shift: true),
        ]),
      ]),
    ],
  };
}

/// Turns key presses into [ReviewAction]s while the screen is in front.
///
/// Listens ahead of the focus tree rather than inside it. So the keys work
/// whatever was clicked last, and a button that has the focus reacts to Enter
/// but can't take the arrows or Space away from the photo.
class ReviewKeyboard extends ConsumerStatefulWidget {
  const ReviewKeyboard({
    super.key,
    required this.active,
    required this.onAction,
    required this.child,
  });

  /// False while another tab of the app is shown.
  final bool active;
  final ValueChanged<ReviewAction> onAction;
  final Widget child;

  @override
  ConsumerState<ReviewKeyboard> createState() => _ReviewKeyboardState();
}

class _ReviewKeyboardState extends ConsumerState<ReviewKeyboard> {
  final _focusManager = FocusManager.instance;

  @override
  void initState() {
    super.initState();
    _focusManager.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    _focusManager.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    // An open dialog or menu is a route of its own on top of this one.
    if (!widget.active || !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return KeyEventResult.ignored;
    }
    final layout = ref.read(cullControllerProvider).layout;
    for (final shortcut in reviewShortcuts(layout).values.expand((s) => s)) {
      if (!shortcut.keys.any((key) => key.accepts(event))) continue;
      // Enter belongs to the button that has the focus, if there is one.
      if (_enterKeys.contains(event.logicalKey) &&
          _focusManager.primaryFocus is! FocusScopeNode) {
        return KeyEventResult.ignored;
      }
      if (event is! KeyRepeatEvent || shortcut.repeats) {
        widget.onAction(shortcut.action);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shows the keys that work in [layout].
Future<void> showReviewShortcuts(BuildContext context, ReviewLayout layout) =>
    showAppDialog(
      context,
      (context) => AlertDialog(
        scrollable: true,
        title: const Text('Keyboard shortcuts'),
        content: _ShortcutList(reviewShortcuts(layout)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );

class _ShortcutList extends StatelessWidget {
  const _ShortcutList(this.groups);

  final Map<String, List<ReviewShortcut>> groups;

  @override
  Widget build(BuildContext context) {
    final [decide, move, look] = [
      for (final MapEntry(key: heading, value: shortcuts) in groups.entries)
        _ShortcutGroup(heading, shortcuts),
    ];
    const gap = SizedBox(height: 16);
    if (MediaQuery.sizeOf(context).width < 700 * textScaleOf(context)) {
      return SizedBox(
        width: 380,
        child: Column(children: [decide, gap, move, gap, look]),
      );
    }
    // Side by side, all of them are in sight even in a small window.
    return SizedBox(
      width: 640,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Column(children: [decide, gap, move])),
          const SizedBox(width: 40),
          Expanded(child: look),
        ],
      ),
    );
  }
}

class _ShortcutGroup extends StatelessWidget {
  const _ShortcutGroup(this.heading, this.shortcuts);

  final String heading;
  final List<ReviewShortcut> shortcuts;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(heading, style: text.titleSmall),
        ),
        const SizedBox(height: 4),
        for (final shortcut in shortcuts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    shortcut.label,
                    style:
                        text.bodyMedium?.copyWith(color: AppColors.inkMuted),
                  ),
                ),
                const SizedBox(width: 12),
                for (final (i, key) in shortcut.keys.indexed) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        'or',
                        style: text.bodySmall
                            ?.copyWith(color: AppColors.inkFaint),
                      ),
                    ),
                  for (final (j, cap) in key.caps.indexed) ...[
                    if (j > 0) const SizedBox(width: 3),
                    cap,
                  ],
                ],
              ],
            ),
          ),
      ],
    );
  }
}
