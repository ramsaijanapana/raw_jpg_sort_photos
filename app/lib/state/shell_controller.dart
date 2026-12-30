import 'package:flutter_riverpod/flutter_riverpod.dart';

enum ShellTab { sort, review }

/// The screen in front, so one screen can hand over to the other.
class ShellController extends Notifier<ShellTab> {
  @override
  ShellTab build() => ShellTab.sort;

  void show(ShellTab tab) => state = tab;
}

final shellTabProvider =
    NotifierProvider<ShellController, ShellTab>(ShellController.new);
