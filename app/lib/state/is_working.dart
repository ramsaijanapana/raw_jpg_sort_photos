import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'export_controller.dart';
import 'sort_controller.dart';

/// Whether photos are being moved, copied or put back.
final isWorkingProvider = Provider<bool>(
  (ref) =>
      ref.watch(sortControllerProvider.select((sort) => sort.busy)) ||
      ref.watch(
        exportControllerProvider
            .select((export) => export.phase == ExportPhase.running),
      ),
);
