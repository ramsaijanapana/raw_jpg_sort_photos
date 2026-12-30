import 'dart:io';
import 'package:path/path.dart' as p;
import 'cull_session.dart';
import 'decision_keeper.dart';
import 'models.dart';
import 'path_lock.dart';
import 'photo_transfer.dart';

/// Exports kept photos to [destination].
///
/// For every [PhotoPair] whose id is flagged [CullFlag.keep] in [session]:
/// - Always copies [pair.raw] to [destination]
/// - Copies [pair.jpg] too when [includeJpgs] is true, or when it is all there
///   is of the photo
/// - Copies the XMP sidecars of these files when [includeSidecars] is true
///
/// Never overwrites. A photo that is already at the destination is not copied
/// again, and one whose name is taken by a different photo gets a number, the
/// same for all of its files.
///
/// Returns an [ExportResult] describing what happened, failures included: one
/// file that cannot be read or written does not stop the others. Throws a
/// [FileSystemException] when [destination] cannot be created or read. While
/// something else brings files into it, the export waits for its turn.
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
  final lock =
      await PathLock.of([destination.path], shouldCancel: shouldCancel);
  if (lock == null) {
    return ExportResult(
      copied: 0,
      outputPath: destination.path,
      cancelled: true,
    );
  }
  try {
    await destination.create(recursive: true);
    final folder = await DestinationFolder.open(destination.path);
    // What arrives in the RAW/ or JPG/ of a shoot joins the photos there.
    final name = p.basename(destination.path).toUpperCase();
    final shoot =
        const {'RAW', 'JPG'}.contains(name) ? destination.parent : null;
    final decisions =
        await DecisionKeeper.of(destination, others: [?shoot]);

    // Photos that share a JPG, such as a CR2 and the DNG made from it, go
    // together: the JPG only once, and all of them under the same number.
    final photos = <List<TransferFile>>[];
    final byPath = <String, List<TransferFile>>{};
    for (final pair in pairs) {
      if (session.flagFor(pair.id) != CullFlag.keep) continue;
      final files = TransferFile.withSidecars(
        [
          if (pair.raw case final raw?) TransferFile(raw, folder),
          if (pair.jpg case final jpg? when includeJpgs || pair.raw == null)
            TransferFile(jpg, folder),
        ],
        includeSidecars ? pair.sidecars : const [],
      );
      final others =
          files.map((file) => byPath[file.file.path]).nonNulls.toSet();
      files.removeWhere((file) => byPath.containsKey(file.file.path));
      // Unless they have the very same name, and need different numbers.
      final names = {for (final file in files) file.name.toLowerCase()};
      others.removeWhere(
        (photo) => photo.any((file) => names.contains(file.name.toLowerCase())),
      );
      final List<TransferFile> photo;
      if (others.isEmpty) {
        photos.add(photo = files);
      } else {
        photo = others.first..addAll(files);
      }
      for (final file in files) {
        byPath[file.file.path] = photo;
      }
    }

    final transfer = PhotoTransfer(
      photos,
      move: false,
      onConflict: ConflictPolicy.keepBoth,
      source: source,
      destination: destination,
      folders: [folder],
    );
    final total = byPath.length;
    var current = 0;
    await transfer.run(
      beforeEach: (file) {
        current++;
        onProgress?.call(
          SortProgress(current: current, total: total, fileName: file.name),
        );
      },
      shouldCancel: shouldCancel,
    );

    final arrived = transfer.filesThat(TransferOutcome.arrived).toList();
    final decisionProblems = await decisions.follow(
      copied: [
        for (final TransferFile(:file, :target) in arrived) ...[
          FileMove(from: file.path, to: target!),
          // A drive can also know this folder as "raw", but the shoot does not.
          if (shoot != null)
            FileMove(
              from: file.path,
              to: p.join(shoot.path, name, p.basename(target)),
            ),
        ],
      ],
    );
    return ExportResult(
      copied: arrived.length,
      outputPath: destination.path,
      alreadyThere: transfer.filesThat(TransferOutcome.alreadyThere).length,
      renamed:
          photos.where((files) => files.any((file) => file.renamed)).length,
      failures: [...transfer.failures, ...decisionProblems],
      cancelled: transfer.cancelled,
      stoppedReason: transfer.stoppedReason,
    );
  } finally {
    lock.release();
  }
}
