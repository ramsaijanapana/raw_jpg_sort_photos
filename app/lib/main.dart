import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'services/desktop_window.dart';
import 'services/folder_access_service.dart';
import 'services/prefs_service.dart';
import 'services/stay_awake.dart';
import 'ui/app_shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      const ['Barlow'],
      await rootBundle.loadString('assets/fonts/OFL.txt'),
    );
  });

  final prefs = await PrefsService.open();
  await FolderAccessService(prefs).restoreAll();

  // Set up the window on desktop (but not inside flutter test).
  final isDesktop = !kIsWeb &&
      (Platform.isLinux || Platform.isMacOS || Platform.isWindows);
  final isTest = Platform.environment['FLUTTER_TEST'] == 'true';

  if (isDesktop) {
    // Room for the thumbnails of a whole shoot, so that jumping back in it does
    // not mean to wait for them again. Phones do not have that much memory.
    PaintingBinding.instance.imageCache
      ..maximumSize = 4000
      ..maximumSizeBytes = 256 << 20;
  }

  if (isDesktop && !isTest) {
    try {
      await windowManager.ensureInitialized();
      if (!Platform.isMacOS) await DesktopWindow(prefs).open();
    } catch (e) {
      // The window then opens the way the runner made it.
      debugPrint('Could not set up the window: $e');
    }
  }

  runApp(ProviderScope(
    overrides: [
      prefsServiceProvider.overrideWithValue(prefs),
    ],
    child: const PhotoSorterApp(),
  ));
}

class PhotoSorterApp extends ConsumerWidget {
  const PhotoSorterApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(stayAwakeProvider);
    return MaterialApp(
      title: 'Photo Sorter',
      theme: buildAppTheme(),
      debugShowCheckedModeBanner: false,
      home: const AppShell(),
    );
  }
}
