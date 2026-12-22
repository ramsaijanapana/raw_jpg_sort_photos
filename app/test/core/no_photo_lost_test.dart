import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/exporter.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/scanner.dart';
import 'package:photo_sorter/core/sorter.dart';

import 'file_helpers.dart';

/// How many stories to play through. For a longer run:
/// `flutter test --dart-define=stories=5000 test/core/no_photo_lost_test.dart`
const stories = int.fromEnvironment('stories', defaultValue: 60);

/// The first story, to play one again or go on after a run.
const first = int.fromEnvironment('first');

/// Everything the app does with files, in any order, on folders full of names
/// that clash. After each step, every file has to be exactly where the result
/// says it is, with its content.
void main() {
  for (var seed = first; seed < first + stories; seed++) {
    test('no photo is lost in story $seed', () => _Story(seed).play());
  }
}

/// Content by path relative to a folder, with `/` between the parts.
typedef Files = Map<String, String>;

class _Story {
  _Story(int seed) : random = Random(seed);

  final Random random;
  final Directory shoot = tempFolder();
  final Directory other = tempFolder();

  /// Where the shoot's `RAW` leads, when that is a link to another drive.
  Directory? otherDrive;

  /// What happened so far, to make sense of a failure.
  final chapters = <String>[];
  var contents = 0;

  /// The last sort in place that can be undone, and what was there before it
  /// if nothing has changed since.
  SortResult? lastSort;
  Files? beforeLastSort;

  bool chance(double probability) => random.nextDouble() < probability;
  T oneOf<T>(List<T> options) => options[random.nextInt(options.length)];

  Future<void> play() async {
    if (chance(0.2)) {
      otherDrive = folderOnOtherDrive();
      if (otherDrive case final drive?) {
        Link(p.join(shoot.path, 'RAW')).createSync(drive.path);
      }
    }
    await importPhotos();
    for (var step = 0; step < 12; step++) {
      final next = oneOf([
        importPhotos,
        deletePhotos,
        decide,
        sortInPlace,
        sortInPlace,
        undo,
        copy,
        copy,
        export,
      ]);
      try {
        await next();
      } catch (_) {
        printOnFailure(chapters.join('\n'));
        rethrow;
      }
    }
  }

  // ---- What the person does ------------------------------------------------

  Future<void> importPhotos() async {
    beforeLastSort = null;
    final card = [
      for (var i = random.nextInt(8) + 1; i > 0; i--)
        oneOf(['', '', '', 'RAW/', 'JPG/']) +
            oneOf(['IMG_1', 'IMG_2', 'img_1', 'IMG_1 (1)', 'Été', 'E\u0301te']),
    ];
    for (final name in card) {
      final extensions = name.startsWith('RAW/')
          ? ['.ARW', '.CR2', '.xmp']
          : name.startsWith('JPG/')
              ? ['.JPG', '.xmp']
              : ['.ARW', '.CR2', '.JPG', '.jpeg', '.xmp', '.ARW.xmp', '.txt'];
      for (final extension in extensions) {
        if (chance(0.5)) continue;
        final path = '$name$extension';
        if (exists(shoot, path)) continue;
        // Some of it is on the drive already, from an earlier import.
        final known = [
          for (final folder in [shoot, other])
            for (final MapEntry(:key, :value) in filesIn(folder).entries)
              if (p.extension(key) == p.extension(path) &&
                  !value.startsWith('->'))
                value,
        ];
        put(
          shoot,
          path,
          known.isNotEmpty && chance(0.3)
              ? oneOf(known)
              // All of the same length, so that size never tells them apart.
              : 'content ${(contents++).toString().padLeft(6, '0')}',
        );
      }
    }
    if (chance(0.2) && !exists(shoot, 'IMG_3.ARW')) {
      put(shoot, 'elsewhere/IMG_3.ARW', 'linked');
      linkOrSkip(p.join(shoot.path, 'IMG_3.ARW'), 'elsewhere/IMG_3.ARW');
    }
    chapters.add('import: ${filesIn(shoot)}');
  }

  Future<void> deletePhotos() async {
    beforeLastSort = null;
    for (final folder in [shoot, other]) {
      filesIn(folder).forEach((name, content) {
        final isLinked = content == 'linked' || content.startsWith('->');
        if (isLinked || chance(0.8)) return;
        File(p.join(folder.path, name)).deleteSync();
      });
    }
    chapters.add('delete: ${filesIn(shoot)}, other: ${filesIn(other)}');
  }

  Future<void> decide() async {
    final session = await CullSession.load(shoot);
    for (final photo in await scanPhotos(shoot)) {
      if (chance(0.7)) session.setFlag(photo.id, oneOf(CullFlag.values));
    }
    expect(await session.save(shoot), isTrue);
    chapters.add('decide: ${session.flags}');
  }

  // ---- What the app does ---------------------------------------------------

  Future<void> sortInPlace() async {
    final before = filesIn(shoot);
    final decisions = await decisionsByPath();
    final deleted = <String, String>{};

    final (:policy, :sidecars, :result) = await sort(shoot, deleted);

    before.removeWhere((name, _) => deleted.containsKey(name));
    expect(result.moved, isTrue);
    final moves = [
      for (final move in result.moves)
        (from: relative(shoot, move.from), to: relative(shoot, move.to)),
    ];
    final after = filesIn(shoot);
    expect(after, moved(before, moves));
    expect(result.photoCount + result.sidecarCount, moves.length);
    checkNumbers(moves);
    checkAccounts(result, before, after, deleted);
    if (policy == ConflictPolicy.keepBoth) expect(result.conflicts, isEmpty);
    if (!sidecars) expect(result.sidecarCount, 0);
    await checkDecisions(decisions, moves);
    if (result.canUndo) {
      lastSort = result;
      beforeLastSort = before;
    }
    if (deleted.isNotEmpty) beforeLastSort = null;
  }

  Future<void> undo() async {
    final sort = lastSort;
    if (sort == null) return;
    lastSort = null;
    final before = filesIn(shoot);
    final decisions = await decisionsByPath();

    final result = await undoSort(sort);

    chapters.add('undo: $result, ${result.failures}');
    final failed = {for (final failure in result.failures) failure.path};
    final moves = [
      for (final move in sort.moves.reversed)
        if (!failed.contains(move.to))
          (from: relative(shoot, move.to), to: relative(shoot, move.from)),
    ];
    final after = filesIn(shoot);
    expect(after, moved(before, moves));
    expect(result.restored, moves.length);
    await checkDecisions(decisions, moves);
    if (beforeLastSort case final expected?) {
      expect(result.failures, isEmpty);
      expect(after, expected);
    }
    beforeLastSort = null;
  }

  Future<void> copy() async {
    final source = filesIn(shoot);
    final before = filesIn(other);
    final deleted = <String, String>{};

    final (:policy, sidecars: _, :result) = await sort(other, deleted);

    if (deleted.isNotEmpty) beforeLastSort = null;
    source.removeWhere((name, _) => deleted.containsKey(name));
    expect(result.moved, isFalse);
    expect(result.moves, isEmpty);
    expect(filesIn(shoot), source, reason: 'copying leaves the originals');
    final after = filesIn(other);
    final copied = result.photoCount + result.sidecarCount;
    checkAdded(before, after, copied, source.values);
    checkAccounts(result, source, after, deleted);
    if (policy == ConflictPolicy.keepBoth) expect(result.conflicts, isEmpty);

    // Without the files that are gone, the others may no longer be one photo.
    if (result.cancelled || deleted.isNotEmpty) return;
    final again = await sortPhotos(
      input: shoot,
      output: other,
      onConflict: policy,
      includeSidecars: true,
    );
    expect(again.photoCount, 0, reason: 'everything is there already');
  }

  Future<void> export() async {
    beforeLastSort = null;
    final destination = oneOf([
      other,
      other,
      shoot,
      Directory(p.join(shoot.path, 'JPG')),
    ]);
    final photos = await scanPhotos(shoot);
    final kept = [
      for (final photo in photos)
        if (chance(0.6)) photo,
    ];
    final includeJpgs = chance(0.5);
    final sidecars = chance(0.5);
    final source = filesIn(shoot);
    final before = filesIn(destination);
    Future<ExportResult> export({bool Function()? shouldCancel}) => exportKept(
          source: shoot,
          destination: destination,
          pairs: photos,
          session: CullSession({
            for (final photo in kept) photo.id: CullFlag.keep,
          }),
          includeJpgs: includeJpgs,
          includeSidecars: sidecars,
          shouldCancel: shouldCancel,
        );

    final stopAfter = chance(0.2) ? random.nextInt(4) : photos.length;
    var checks = 0;
    final result = await export(shouldCancel: () => checks++ >= stopAfter);

    final name = p.basename(destination.path);
    chapters.add('export ${kept.map((photo) => photo.id)} to $name: $result');
    final after = filesIn(destination);
    checkAdded(before, after, result.copied, [
      ...source.values,
      // A photo that is shown through a link arrives as a real file.
      'linked',
    ]);
    if (destination == other) expect(filesIn(shoot), source);
    if (result.cancelled) return;
    // Only edits can be in the way: photos always find a place.
    expect(
      result.failures.map((failure) => p.extension(failure.path)),
      everyElement('.xmp'),
    );
    for (final photo in kept) {
      for (final file in [photo.raw, if (includeJpgs) photo.jpg].nonNulls) {
        expect(
          [
            for (final MapEntry(:key, :value) in after.entries)
              if (!key.contains('/')) value,
          ],
          anyOf(
            contains(file.readAsStringSync()),
            // The link itself, when the shoot is exported into itself.
            contains('-> elsewhere/IMG_3.ARW'),
          ),
        );
      }
    }
    await export();
    Files photosOf(Files files) =>
        Map.of(files)..removeWhere((name, _) => p.extension(name) == '.xmp');
    expect(photosOf(filesIn(destination)), photosOf(after));
  }

  Future<({ConflictPolicy policy, bool sidecars, SortResult result})> sort(
    Directory output,
    Files deleted,
  ) async {
    final policy = oneOf(ConflictPolicy.values);
    final sidecars = chance(0.7);
    final stopAfter = chance(0.2) ? random.nextInt(4) : 1 << 20;
    final withAccidents = chance(0.2);
    var checks = 0;
    final result = await sortPhotos(
      input: shoot,
      output: output,
      onConflict: policy,
      includeSidecars: sidecars,
      shouldCancel: () => checks++ >= stopAfter,
      onProgress: (progress) {
        if (!withAccidents || !chance(0.2)) return;
        // Someone else tidies up in the meantime.
        final file = File(p.join(shoot.path, progress.fileName));
        deleted[progress.fileName] = file.readAsStringSync();
        file.deleteSync();
      },
    );
    chapters.add(
      'sort${output == shoot ? '' : ' to other'}, ${policy.name}: $result, '
      '${result.failures}, ${result.moves}, deleted meanwhile: '
      '${deleted.keys}',
    );
    return (policy: policy, sidecars: sidecars, result: result);
  }

  // ---- Checks --------------------------------------------------------------

  /// What is left of [files] and where, after [moves]. Fails when one of them
  /// ends where something else is.
  Files moved(Files files, List<({String from, String to})> moves) {
    final result = Map.of(files);
    for (final (:from, :to) in moves) {
      expect(result, isNot(contains(to)), reason: '$from replaced $to');
      expect(result, contains(from));
      result[to] = result.remove(from)!;
    }
    return result;
  }

  /// Files with the same name but for the extension have to stay together.
  void checkNumbers(List<({String from, String to})> moves) {
    final numbers = <String, Set<String>>{};
    for (final (:from, :to) in moves) {
      final name = p.basename(to);
      final number = [
        if (name == from) '',
        for (final match in RegExp(r' \(\d+\)').allMatches(name))
          if (name.replaceRange(match.start, match.end, '') == from) match[0]!,
      ];
      expect(number, isNotEmpty, reason: '$from became $to');
      (numbers[from.split('.').first] ??= {}).add(number.first);
    }
    numbers.forEach((stem, used) {
      expect(used, hasLength(1), reason: 'the files of $stem were torn apart');
    });
  }

  /// Every photo that was to be sorted is either there now, or the result says
  /// why it is not.
  void checkAccounts(
    SortResult result,
    Files source,
    Files after,
    Files deleted,
  ) {
    expect(result.stoppedReason, isNull);
    final failed = {for (final f in result.failures) p.basename(f.path)};
    expect(
      failed.where((name) => p.extension(name) != '.xmp'),
      everyElement(isIn(deleted.keys)),
    );
    if (result.cancelled) return;
    final photos = {
      for (final MapEntry(:key, :value) in source.entries)
        if (!key.contains('/') &&
            !value.startsWith('->') &&
            const {'.arw', '.cr2', '.jpg', '.jpeg'}
                .contains(p.extension(key).toLowerCase()))
          key: value,
      ...deleted,
    };
    expect(photos, hasLength(result.total));
    final conflicts = {for (final path in result.conflicts) p.basename(path)};
    photos.forEach((name, content) {
      if (failed.contains(name) || conflicts.contains(name)) return;
      final isRaw = const {'.ARW', '.CR2'}.contains(p.extension(name));
      final folder = isRaw ? 'RAW/' : 'JPG/';
      expect(
        [
          for (final MapEntry(:key, :value) in after.entries)
            if (key.startsWith(folder)) value,
        ],
        contains(content),
        reason: '$name is not in $folder, and nobody says so',
      );
    });
  }

  /// Nothing that was [before] may have changed, and what is new has to be a
  /// copy of a file of the shoot.
  void checkAdded(
    Files before,
    Files after,
    int count,
    Iterable<String> originals,
  ) {
    final added = Map.of(after);
    before.forEach((name, content) {
      expect(added.remove(name), content, reason: '$name was replaced');
    });
    expect(added.values, everyElement(isIn(originals.toList())));
    expect(added, hasLength(count));
  }

  Future<Map<String, CullFlag>> decisionsByPath() async {
    final session = await CullSession.load(shoot);
    expect(session.loadIssue, isNull);
    return {
      for (final photo in await scanPhotos(shoot))
        relative(shoot, photo.primary.path): session.flagFor(photo.id),
    };
  }

  /// Every photo has the decision that it had before [moves].
  Future<void> checkDecisions(
    Map<String, CullFlag> before,
    List<({String from, String to})> moves,
  ) async {
    final after = await decisionsByPath();
    final paths = {for (final (:from, :to) in moves) from: to};
    before.forEach((path, decision) {
      final now = paths[path] ?? path;
      // A JPG can also have become the preview of a RAW.
      if (after[now] case final found?) {
        expect(found, decision, reason: 'of $path, now $now');
      }
    });
  }

  // ---- Files ---------------------------------------------------------------

  Files filesIn(Directory folder) {
    if (!folder.existsSync()) return {};
    final files = treeOf(folder)..remove(cullSessionFileName);
    if (otherDrive case final drive? when folder == shoot) {
      treeOf(drive).forEach((name, content) => files['RAW/$name'] = content);
    }
    expect(
      files.keys.where((name) => p.basename(name).startsWith('.')),
      isEmpty,
      reason: 'unfinished files were left behind',
    );
    return files;
  }

  bool exists(Directory folder, String name) =>
      FileSystemEntity.typeSync(
        p.join(folder.path, name),
        followLinks: false,
      ) !=
      FileSystemEntityType.notFound;

  String relative(Directory folder, String path) =>
      p.split(p.relative(path, from: folder.path)).join('/');
}
