import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Shows the dialog that [builder] makes. All dialogs of the app come this way.
///
/// At first it only closes with its own buttons. The second click of a double
/// click lands beside what the first one opened, and would close it again.
Future<T?> showAppDialog<T>(BuildContext context, WidgetBuilder builder) =>
    showDialog<T>(
      context: context,
      builder: (context) => _JustOpened(child: builder(context)),
    );

class _JustOpened extends StatefulWidget {
  const _JustOpened({required this.child});

  final Widget child;

  @override
  State<_JustOpened> createState() => _JustOpenedState();
}

class _JustOpenedState extends State<_JustOpened> {
  bool _isNew = true;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(doubleClickTime, () => setState(() => _isNew = false));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_isNew, child: widget.child);
}
