import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/export_controller.dart';
import '../state/sort_controller.dart';

/// Answered by MainActivity.kt, AppDelegate.swift, MainFlutterWindow.swift and
/// flutter_window.cpp. Linux has no answer.
const stayAwakeChannel = MethodChannel('photo_sorter/stay_awake');

/// Whether photos are being moved, copied or put back.
final isWorkingProvider = Provider<bool>(
  (ref) =>
      ref.watch(sortControllerProvider.select((sort) => sort.busy)) ||
      ref.watch(
        exportControllerProvider
            .select((export) => export.phase == ExportPhase.running),
      ),
);

/// Keeps a phone from locking itself and a computer from going to sleep while
/// [isWorkingProvider] is true, for as long as somebody watches this.
///
/// Either would stop the work halfway, until the person comes back to find
/// that it is not done.
final stayAwakeProvider = Provider<void>((ref) {
  ref.listen(isWorkingProvider, (_, isWorking) async {
    try {
      await stayAwakeChannel.invokeMethod<void>('stayAwake', isWorking);
    } on PlatformException catch (e) {
      debugPrint('Could not change whether to stay awake: $e');
    } on MissingPluginException {
      // Running without the native side, as on Linux and in tests.
    }
  });
});
