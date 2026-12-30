import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// Keeps a press from counting for something that has only just appeared under
/// the finger.
///
/// Where one button takes the place of another, the second click of a double
/// click and a key that is still held down would do what the new one says.
class PressGuard extends StatefulWidget {
  const PressGuard({super.key, required this.purpose, required this.child});

  /// What the controls in [child] are about. After it has changed, they take
  /// no press for the time of a double click, and nothing shows that.
  final Object? purpose;

  final Widget child;

  @override
  State<PressGuard> createState() => _PressGuardState();
}

class _PressGuardState extends State<PressGuard> {
  static final _keys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };

  /// The fingers and mouse buttons that are down.
  final _pointers = <int>{};
  bool _isNew = false;
  Timer? _timer;

  @override
  void didUpdateWidget(PressGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.purpose == oldWidget.purpose) return;
    _pointers.forEach(GestureBinding.instance.cancelPointer);
    _isNew = true;
    _timer?.cancel();
    _timer = Timer(doubleClickTime, () => _isNew = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    if (_isNew) GestureBinding.instance.cancelPointer(event.pointer);
  }

  void _onUp(PointerEvent event) => _pointers.remove(event.pointer);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) =>
      _keys.contains(event.logicalKey) && (_isNew || event is KeyRepeatEvent)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _onKey,
        child: Listener(
          onPointerDown: _onDown,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          child: widget.child,
        ),
      );
}
