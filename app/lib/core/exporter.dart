import 'dart:io';
import 'package:path/path.dart' as p;
import 'cull_session.dart';
import 'models.dart';

/// Exports kept photos to [destination].
///
/// For every [PhotoPair] whose stem is flagged [CullFlag.keep] in [session]:
/// - Always copies [pair.raw] to [destination]
/// - When [includeJpgs] is true and [pair.jpg] is non-null, copies the JPG too
///
/// Overwrites existing files at the destination (matches Python shutil.copy2
/// behavior). Returns an [ExportResult] with the count of files copied.
Future<ExportResult> exportKept({
  required Directory source,
  required Directory destination,
  required List<PhotoPair> pairs,
  required CullSession session,
  required bool includeJpgs,
  bool includeSidecars = false,
  void Function(SortProgress)? onProgress,
  bool Function()? shouldCancel,
}) async {
  await destination.create(recursive: true);

  int copied = 0;

  for (final pair in pairs) {
    if (session.flagFor(pair.id) != CullFlag.keep) continue;

    // Copy RAW file — skip silently if it no longer exists on disk.
    final raw = pair.raw;
    if (raw != null && await raw.exists()) {
      final rawDest = File(p.join(destination.path, p.basename(raw.path)));
      await raw.copy(rawDest.path);
      copied++;
    }

    // Copy JPG if requested and available — skip silently if missing.
    if (includeJpgs && pair.jpg != null) {
      if (await pair.jpg!.exists()) {
        final jpgDest = File(p.join(destination.path, p.basename(pair.jpg!.path)));
        await pair.jpg!.copy(jpgDest.path);
        copied++;
      }
    }
  }

  return ExportResult(
    copied: copied,
    outputPath: destination.path,
  );
}
