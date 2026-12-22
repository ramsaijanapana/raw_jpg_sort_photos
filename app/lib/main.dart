import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'services/prefs_service.dart';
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

  final prefs = await SharedPreferences.getInstance();

  // Initialise window_manager on desktop (but not inside flutter test).
  final isDesktop = !kIsWeb &&
      (Platform.isLinux || Platform.isMacOS || Platform.isWindows);
  final isTest = Platform.environment['FLUTTER_TEST'] == 'true';

  if (isDesktop && !isTest) {
    try {
      await windowManager.ensureInitialized();
      const options = WindowOptions(
        minimumSize: Size(720, 600),
        size: Size(1100, 760),
        title: 'Photo Sorter',
      );
      await windowManager.waitUntilReadyToShow(options, () async {
        // Match the title bar to the app, which is always dark.
        await windowManager.setBrightness(Brightness.dark);
        await windowManager.center();
        await windowManager.show();
        await windowManager.focus();
      });
    } catch (_) {
      // Ignore window_manager errors so tests and CI don't break.
    }
  }

  runApp(ProviderScope(
    overrides: [
      prefsServiceProvider.overrideWithValue(PrefsService(prefs)),
    ],
    child: const PhotoSorterApp(),
  ));
}

class PhotoSorterApp extends StatelessWidget {
  const PhotoSorterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Photo Sorter',
      theme: buildAppTheme(),
      debugShowCheckedModeBanner: false,
      home: const AppShell(),
    );
  }
}
