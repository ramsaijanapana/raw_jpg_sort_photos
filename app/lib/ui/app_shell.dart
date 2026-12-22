import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/folder_access_service.dart';
import '../state/cull_controller.dart';
import '../state/shell_controller.dart';
import '../state/sort_controller.dart';
import 'close_guard.dart';
import 'review/review_screen.dart';
import 'sort/sort_screen.dart';
import 'theme.dart';

/// Holds the two screens and the ways between them: a rail or a bar, two
/// shortcuts, and Android's back.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // On a computer, that is when the window gets the focus back.
    _lifecycle = AppLifecycleListener(onResume: _onReturn);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// People leave the window to copy photos into a folder, to make room on a
  /// drive or to connect it again.
  Future<void> _onReturn() async {
    _updatePlan();
    unawaited(ref.read(cullControllerProvider.notifier).finishSaving());
    await ref.read(folderAccessProvider).restoreClosed();
    // Review offers those of the recent folders that are there.
    if (mounted) setState(() {});
  }

  void _updatePlan() {
    final isInView = ref.read(shellTabProvider) == ShellTab.sort &&
        ref.read(sortControllerProvider).plan != null;
    if (isInView) {
      unawaited(ref.read(sortControllerProvider.notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(shellTabProvider);
    ref.listen(shellTabProvider, (_, _) => _updatePlan());
    void show(ShellTab tab) => ref.read(shellTabProvider.notifier).show(tab);

    return PopScope(
      // Back leaves the app from Sort only. From Review it goes to Sort.
      canPop: tab == ShellTab.sort,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) show(ShellTab.sort);
      },
      child: CloseGuard(
        child: CallbackShortcuts(
          bindings: {
            for (final MapEntry(key: tab, value: destination)
                in _destinations.entries)
              destination.shortcut: () => show(tab),
          },
          child: _ShellLayout(tab: tab, onSelected: show),
        ),
      ),
    );
  }
}

/// How one of the screens appears in the navigation.
class _Destination {
  const _Destination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.key,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// Goes to the screen, together with Ctrl, or Cmd on Apple's systems.
  final LogicalKeyboardKey key;

  SingleActivator get shortcut =>
      SingleActivator(key, control: !_isApple, meta: _isApple);

  String get shortcutLabel => '${_isApple ? 'Cmd' : 'Ctrl'}+${key.keyLabel}';

  static bool get _isApple =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;
}

const _destinations = {
  ShellTab.sort: _Destination(
    label: 'Sort',
    icon: Icons.drive_file_move_outline,
    selectedIcon: Icons.drive_file_move,
    key: LogicalKeyboardKey.digit1,
  ),
  ShellTab.review: _Destination(
    label: 'Review',
    icon: Icons.photo_library_outlined,
    selectedIcon: Icons.photo_library,
    key: LogicalKeyboardKey.digit2,
  ),
};

/// The screens with a rail beside them on a wide window, or a bar below them
/// on a phone. Held sideways, a phone has no height to spare for a bar.
class _ShellLayout extends StatelessWidget {
  const _ShellLayout({required this.tab, required this.onSelected});

  final ShellTab tab;
  final ValueChanged<ShellTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final Size(:width, :height) = MediaQuery.sizeOf(context);
    final isWide = width >= compactWidth;
    final hasRail = isWide || height < lowHeight && width > height;
    final theme = Theme.of(context);
    return Theme(
      // The phone layout is made for fingers, whatever it runs on.
      data: isWide
          ? theme
          : theme.copyWith(
              visualDensity: VisualDensity.standard,
              materialTapTargetSize: MaterialTapTargetSize.padded,
            ),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // The clock and battery of a phone sit on the app's dark background.
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: AppColors.panel,
        ),
        // One scaffold for both layouts. The screens keep their place in it, and
        // with that what they show, when the window is resized.
        child: Scaffold(
          body: Row(
            children: [
              if (hasRail) ...[_rail(), const VerticalDivider()],
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  // The rail already keeps clear of a notch on its side.
                  removeLeft: hasRail,
                  child: _Screens(tab),
                ),
              ),
            ],
          ),
          bottomNavigationBar: hasRail ? null : _bar(),
        ),
      ),
    );
  }

  Widget _rail() => NavigationRail(
        labelType: NavigationRailLabelType.all,
        selectedIndex: tab.index,
        onDestinationSelected: (i) => onSelected(ShellTab.values[i]),
        destinations: [
          for (final destination in _destinations.values)
            NavigationRailDestination(
              icon: Tooltip(
                message: destination.shortcutLabel,
                child: Icon(destination.icon),
              ),
              selectedIcon: Icon(destination.selectedIcon),
              // The rail itself does not tell a screen reader.
              label: Semantics(button: true, child: Text(destination.label)),
            ),
        ],
      );

  Widget _bar() => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.line)),
        ),
        child: NavigationBar(
          selectedIndex: tab.index,
          onDestinationSelected: (i) => onSelected(ShellTab.values[i]),
          destinations: [
            for (final destination in _destinations.values)
              NavigationDestination(
                icon: Icon(destination.icon),
                selectedIcon: Icon(destination.selectedIcon),
                label: destination.label,
              ),
          ],
        ),
      );
}

/// Both screens, of which only the one in front can be seen and used.
class _Screens extends StatefulWidget {
  const _Screens(this.tab);

  final ShellTab tab;

  @override
  State<_Screens> createState() => _ScreensState();
}

class _ScreensState extends State<_Screens> {
  /// Holds on to the keyboard when the control that had it goes, because it
  /// has done its part or its screen is hidden. The next key would otherwise
  /// go to the navigation, or past the shell with its shortcuts.
  final _focus = FocusScopeNode(
    debugLabel: 'Screens',
    // Tab still leads on to the navigation.
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: _focus,
      autofocus: true,
      child: IndexedStack(
        index: widget.tab.index,
        sizing: StackFit.expand,
        children: [
          for (final screen in ShellTab.values)
            // A hidden spinner would redraw the window forever.
            TickerMode(
              enabled: screen == widget.tab,
              child: switch (screen) {
                ShellTab.sort => SortScreen(active: screen == widget.tab),
                ShellTab.review => ReviewScreen(active: screen == widget.tab),
              },
            ),
        ],
      ),
    );
  }
}
