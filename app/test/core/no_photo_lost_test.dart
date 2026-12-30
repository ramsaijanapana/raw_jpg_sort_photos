import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_sorter/core/constants.dart';
import 'package:photo_sorter/core/cull_session.dart';
import 'package:photo_sorter/core/exporter.dart';
import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/core/photo_names.dart';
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

/// Paths relative to the shoot.
typedef Move = ({String from, String to});

/// An XMP file, by its path in the shoot, with the files of its photos.
///
/// Where names differ in nothing but case, whose edits they are is not clear.
typedef Edits = ({
  String path,
  String content,
  Set<String> photos,
  bool isClear,
});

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

  /// All of the same length, so that size never tells them apart.
  String newContent() => 'content ${(contents++).toString().padLeft(6, '0')}';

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
        edit,
        decide,
        sortInPlace,
        sortInPlace,
        undo,
        copy,
        copy,
        export,
        twoAtOnce,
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
              : newContent(),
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

  /// An editor saves its edits next to the photos, wherever these are by now.
  Future<void> edit() async {
    beforeLastSort = null;
    for (final photo in await scanPhotos(shoot)) {
      final path = photo.primary.path;
      if (chance(0.6) || FileSystemEntity.isLinkSync(path)) continue;
      final name = chance(0.3) ? path : p.withoutExtension(path);
      File('$name.xmp').writeAsStringSync(newContent());
    }
    chapters.add('edit: ${filesIn(shoot)}');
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
    final edits = await findEdits();

    final (:policy, :sidecars, :result, :deleted, :brought) =
        await sort(shoot, shoot);

    before
      ..removeWhere((name, _) => deleted.containsKey(name))
      ..addAll(brought);
    expect(result.moved, isTrue);
    final moves = [
      for (final move in result.moves)
        (from: relative(shoot, move.from), to: relative(shoot, move.to)),
    ];
    final after = filesIn(shoot);
    expect(after, moved(before, moves));
    expect(result.photoCount + result.sidecarCount, moves.length);
    checkNumbers(moves);
    checkTogether(result.failures, [for (final move in result.moves) move.from]);
    checkAccounts(result, before, after, deleted);
    if (policy == ConflictPolicy.keepBoth) expect(result.conflicts, isEmpty);
    if (!sidecars) expect(result.sidecarCount, 0);
    await checkDecisions(decisions, moves);
    if (sidecars) {
      final excused = {...failedIn(result.failures), ...deleted.keys};
      await checkEdits(edits, moves, excused: excused);
    }
    if (result.canUndo) {
      lastSort = result;
      beforeLastSort = before;
    }
    if (deleted.isNotEmpty || brought.isNotEmpty) beforeLastSort = null;
  }

  Future<void> undo() async {
    final sort = lastSort;
    if (sort == null) return;
    lastSort = null;
    final before = filesIn(shoot);
    final decisions = await decisionsByPath();
    final edits = await findEdits();

    final (:brought, :visit) = visitor(
      shoot,
      [for (final move in sort.moves) relative(shoot, move.from)],
      moving: true,
    );
    final result = await undoSort(sort, onProgress: (_) => visit());

    chapters.add(
      'undo: $result, ${result.failures}, brought meanwhile: $brought',
    );
    if (brought.isNotEmpty) beforeLastSort = null;
    before.addAll(brought);
    final failed = failedIn(result.failures);
    final moves = [
      for (final move in sort.moves.reversed)
        if (relative(shoot, move.to) case final from
            when !failed.contains(from))
          (from: from, to: relative(shoot, move.from)),
    ];
    expect(result.restored, moves.length);
    checkTogether(result.failures, [for (final move in moves) move.from]);
    final after = filesIn(shoot);
    final newEdits = [
      for (final path in before.keys)
        if (!after.containsKey(path) && !moves.any((m) => m.from == path))
          alongWith(moves, edits.firstWhere((edits) => edits.path == path)),
    ];
    expect(result.sidecarCount, newEdits.length);
    moves.addAll(newEdits);
    expect(after, moved(before, moves));
    await checkDecisions(decisions, moves);
    await checkEdits(
      edits,
      moves,
      excused: {
        ...failed,
        for (final move in sort.moves) ...[
          // Whatever the sort moved goes back to where it was.
          relative(shoot, move.to),
          // What was there before stays.
          for (final path in move.editsBefore.keys) relative(shoot, path),
        ],
        // So does what the sort had left behind, or what lies elsewhere.
        for (final (:path, content: _, :photos, isClear: _) in edits)
          if (p.dirname(path) == '.' ||
              p.dirname(path) != p.dirname(photos.first))
            path,
      },
    );
    if (beforeLastSort case final expected?) {
      expect(result.failures, isEmpty);
      expect(after, expected);
    }
    beforeLastSort = null;
  }

  /// The folders that a sort made in the shoot, if any.
  List<Directory> get sorted => [
        for (final name in ['RAW', 'JPG'])
          if (exists(shoot, name)) folder(name),
      ];

  Directory folder(String name) => Directory(p.join(shoot.path, name));

  Future<void> copy() async {
    final input = oneOf([shoot, shoot, shoot, ...sorted]);
    final output = oneOf([
      other,
      other,
      other,
      // One of the folders can also be inside the other.
      if (input == shoot) ...[folder('copies'), ...sorted] else shoot,
    ]);
    final originals = filesIn(shoot);
    final source = filesIn(input);
    final before = filesIn(output);
    final decisions = await decisionsByPath();

    final (:policy, sidecars: _, :result, :deleted, :brought) =
        await sort(input, output);

    if (deleted.isNotEmpty || output != other) beforeLastSort = null;
    before.addAll(brought);
    for (final name in deleted.keys) {
      final path = p.join(input.path, name);
      source.remove(name);
      before.remove(relative(output, path));
      originals.remove(relative(shoot, path));
    }
    expect(result.moved, isFalse);
    expect(result.moves, isEmpty);
    checkUntouched(originals);
    if (deleted.isEmpty) await checkDecisions(decisions, const []);
    final after = filesIn(output);
    final copied = result.photoCount + result.sidecarCount;
    checkAdded(before, after, copied, source.values);
    checkAccounts(result, source, after, deleted);
    if (policy == ConflictPolicy.keepBoth) expect(result.conflicts, isEmpty);

    // Without the files that are gone, the others may no longer be one photo.
    if (result.cancelled || deleted.isNotEmpty || brought.isNotEmpty) return;
    final again = await sortPhotos(
      input: input,
      output: output,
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
      other,
      shoot,
      folder('RAW'),
      folder('JPG'),
      folder('best'),
    ]);
    final photos = await scanPhotos(shoot);
    final decisions = await decisionsByPath();
    final kept = [
      for (final photo in photos)
        if (chance(0.6)) photo,
    ];
    final includeJpgs = chance(0.5);
    final sidecars = chance(0.5);
    final source = filesIn(shoot);
    final before = filesIn(destination);
    final (:brought, :visit) = visitor(
      destination,
      [for (final name in source.keys) p.basename(name)],
      moving: false,
    );
    Future<ExportResult> export({bool Function()? shouldCancel}) => exportKept(
          source: shoot,
          destination: destination,
          pairs: photos,
          session: CullSession({
            for (final photo in kept) photo.id: CullFlag.keep,
          }),
          includeJpgs: includeJpgs,
          includeSidecars: sidecars,
          onProgress: (_) => visit(),
          shouldCancel: shouldCancel,
        );

    final stopAfter = chance(0.2) ? random.nextInt(4) : photos.length;
    var checks = 0;
    final result = await export(shouldCancel: () => checks++ >= stopAfter);

    final name = p.basename(destination.path);
    chapters.add(
      'export ${kept.map((photo) => photo.id)} to $name: $result, '
      '${result.failures}, brought meanwhile: $brought',
    );
    before.addAll(brought);
    final after = filesIn(destination);
    checkAdded(before, after, result.copied, [
      ...source.values,
      // A photo that is shown through a link arrives as a real file.
      'linked',
    ]);
    checkUntouched(source);
    await checkDecisions(decisions, const []);
    if (result.cancelled || brought.isNotEmpty) return;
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
        Map.of(files)..removeWhere((name, _) => isEdits(name));
    expect(photosOf(filesIn(destination)), photosOf(after));
  }

  /// Two windows are at work. Which of them gets to a photo first is up to
  /// chance, so all there is to say is that nothing is lost or made up.
  Future<void> twoAtOnce() async {
    beforeLastSort = null;
    final undoable = lastSort;
    lastSort = null;
    final photos = await scanPhotos(shoot);
    final session = CullSession({
      for (final photo in photos)
        if (chance(0.5)) photo.id: CullFlag.keep,
    });
    Future<void> sort(Directory input, Directory output) async {
      final result = await sortPhotos(
        input: input,
        output: output,
        onConflict: ConflictPolicy.keepBoth,
        includeSidecars: true,
      );
      if (result.canUndo) lastSort = result;
    }

    Future<void> export(Directory destination) => exportKept(
          source: shoot,
          destination: destination,
          pairs: photos,
          session: session,
          includeJpgs: true,
          includeSidecars: true,
        );

    final jobs = {
      'sort the shoot': () => sort(shoot, shoot),
      'copy the shoot': () => sort(shoot, other),
      'copy the other folder into it': () => sort(other, shoot),
      'export into it': () => export(shoot),
      'export into its RAW/': () => export(folder('RAW')),
      'export': () => export(other),
      if (undoable != null) 'undo': () => undoSort(undoable),
    };
    final both = [for (var i = 0; i < 2; i++) oneOf([...jobs.keys])];
    chapters.add('at once: ${both.join(' and ')}');
    Files everything() => {
          for (final MapEntry(key: name, :value) in filesIn(other).entries)
            '../$name': value,
          ...filesIn(shoot),
        };
    final before = everything().values.toList();

    await Future.wait([for (final name in both) jobs[name]!()]);

    final after = everything().values.toList();
    expect(after, containsAll(before));
    expect(after.toSet().difference(before.toSet()), isEmpty);
  }

  Future<
      ({
        ConflictPolicy policy,
        bool sidecars,
        SortResult result,
        Files deleted,
        Files brought,
      })> sort(Directory input, Directory output) async {
    final policy = oneOf(ConflictPolicy.values);
    final sidecars = chance(0.7);
    final stopAfter = chance(0.2) ? random.nextInt(4) : 1 << 20;
    // Unless that would take away what is there already.
    final withAccidents = chance(0.2) && (output != shoot || input == shoot);
    final deleted = <String, String>{};
    final (:brought, :visit) = visitor(
      output,
      [
        for (final name in filesIn(input).keys)
          if (!name.contains('/'))
            isRaw(name) || isEdits(name) ? 'RAW/$name' : 'JPG/$name',
      ],
      moving: input == output,
    );
    var checks = 0;
    final result = await sortPhotos(
      input: input,
      output: output,
      onConflict: policy,
      includeSidecars: sidecars,
      shouldCancel: () => checks++ >= stopAfter,
      onProgress: (progress) {
        visit();
        if (!withAccidents || !chance(0.2)) return;
        // Someone else tidies up in the meantime.
        final file = File(p.join(input.path, progress.fileName));
        deleted[progress.fileName] = file.readAsStringSync();
        file.deleteSync();
      },
    );
    chapters.add(
      'sort ${nameOf(input)} into ${nameOf(output)}, ${policy.name}: $result, '
      '${result.failures}, ${result.moves}, deleted meanwhile: '
      '${deleted.keys}, brought meanwhile: $brought',
    );
    return (
      policy: policy,
      sidecars: sidecars,
      result: result,
      deleted: deleted,
      brought: brought,
    );
  }

  /// Another program that brings files into [folder] while the app is at work,
  /// under [names] that this is about to use. It replaces nothing.
  ///
  /// It can come at any time while photos are [moving]. Copies get their names
  /// in the background, so there it comes at the start, when the app has just
  /// looked which names are free. Nothing can be done about a name that is
  /// taken in the very moment in which a photo gets it.
  ({Files brought, void Function() visit}) visitor(
    Directory folder,
    List<String> names, {
    required bool moving,
  }) {
    // Not a file called RAW, for the link of that name.
    final files = names.where((name) => p.extension(name).isNotEmpty).toList();
    var isThere = files.isNotEmpty && chance(0.3);
    final brought = <String, String>{};
    return (
      brought: brought,
      visit: () {
        if (!isThere) return;
        isThere = moving;
        for (final name in moving ? [oneOf(files)] : files) {
          if (chance(0.6) || exists(folder, name)) continue;
          put(folder, name, brought[name] = newContent());
        }
      },
    );
  }

  // ---- Checks --------------------------------------------------------------

  /// What is left of [files] and where, after [moves]. Fails when one of them
  /// ends where something else is.
  Files moved(Files files, List<Move> moves) {
    final result = Map.of(files);
    for (final (:from, :to) in moves) {
      expect(result, isNot(contains(to)), reason: '$from replaced $to');
      expect(result, contains(from));
      result[to] = result.remove(from)!;
    }
    return result;
  }

  /// Photo files with the same name but for the extension stay together.
  void checkNumbers(List<Move> moves) {
    final numbers = <String, Set<String>>{};
    for (final (:from, :to) in moves) {
      final name = p.basename(to);
      final number = [
        if (name == from) '',
        for (final match in RegExp(r' \(\d+\)').allMatches(name))
          if (name.replaceRange(match.start, match.end, '') == from) match[0]!,
      ];
      expect(number, isNotEmpty, reason: '$from became $to');
      if (isEdits(from)) continue;
      (numbers[from.split('.').first] ??= {}).add(number.first);
    }
    numbers.forEach((stem, used) {
      expect(used, hasLength(1), reason: 'the files of $stem were torn apart');
    });
  }

  /// When another program has taken the name of a file, all files of that photo
  /// stay. Otherwise the two would look like one photo.
  void checkTogether(List<FileFailure> failures, List<String> moved) {
    final displaced = {
      for (final FileFailure(:path, :reason) in failures)
        if (!isEdits(path) && reason.contains(isTakenReason)) stemOf(path),
    };
    expect(
      moved.where((path) => !isEdits(path) && displaced.contains(stemOf(path))),
      isEmpty,
    );
  }

  static final isTakenReason =
      RegExp('another file has taken', caseSensitive: false);

  /// Every photo that was to be sorted is either there now, or the result says
  /// why it is not.
  void checkAccounts(
    SortResult result,
    Files source,
    Files after,
    Files deleted,
  ) {
    expect(result.stoppedReason, isNull);
    final failed = {
      for (final f in result.failures) p.basename(f.path): f.reason,
    };
    failed.forEach((name, reason) {
      if (isEdits(name) || deleted.containsKey(name)) return;
      expect(reason, matches(isTakenReason), reason: name);
    });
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
      if (failed.containsKey(name) || conflicts.contains(name)) return;
      final folder = isRaw(name) ? 'RAW/' : 'JPG/';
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
    List<Move> moves,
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

  /// Every XMP file with the photos that it holds edits of.
  Future<List<Edits>> findEdits() async {
    final photosOf = <String, List<PhotoPair>>{};
    for (final photo in await scanPhotos(shoot)) {
      for (final sidecar in photo.sidecars) {
        (photosOf[sidecar.path] ??= []).add(photo);
      }
    }
    final spellings = <String, Set<String>>{};
    for (final path in filesIn(shoot).keys) {
      final stem = stemOf(path);
      (spellings[stem.toLowerCase()] ??= {}).add(stem);
    }
    return [
      for (final MapEntry(key: path, value: photos) in photosOf.entries)
        (
          path: relative(shoot, path),
          content: File(path).readAsStringSync(),
          photos: {
            // The files that it names come first.
            for (final isNamed in [true, false])
              for (final photo in photos)
                for (final file in [photo.raw, photo.jpg].nonNulls)
                  if (isSidecarOf(path, file.path) == isNamed)
                    relative(shoot, file.path),
          },
          isClear: spellings[stemOf(path).toLowerCase()]!.length == 1,
        ),
    ];
  }

  /// The way of edits that nobody moved before, next to one of the [moves].
  Move alongWith(List<Move> moves, Edits edits) {
    final photo = edits.photos
        .expand((file) => moves.where((move) => move.from == file))
        .first;
    final (from, to) = (stemOf(photo.from), stemOf(photo.to));
    final name = p.basename(edits.path);
    return (
      from: edits.path,
      to: from == to ? name : '$to${name.substring(from.length)}',
    );
  }

  /// Every photo still has the edits that it had [before] the [moves], but for
  /// the [excused] ones.
  Future<void> checkEdits(
    List<Edits> before,
    List<Move> moves, {
    required Set<String> excused,
  }) async {
    final after = await findEdits();
    final paths = {for (final (:from, :to) in moves) from: to};
    for (final edits in before) {
      if (!edits.isClear || excused.contains(edits.path)) continue;
      if (excused.contains(edits.photos.first)) continue;
      final photos = {for (final path in edits.photos) paths[path] ?? path};
      bool isNextTo(String edits, String photo) =>
          p.dirname(edits) == p.dirname(photo) && isSidecarOf(edits, photo);
      expect(
        [
          for (final (:path, :content, photos: others, isClear: _) in after)
            if (photos.any((it) => others.contains(it) || isNextTo(path, it)))
              content,
        ],
        contains(edits.content),
        reason: 'the edits ${edits.path} of ${edits.photos}',
      );
    }
  }

  /// All of [files], and what else may be there by now, is in the shoot.
  void checkUntouched(Files files) {
    final now = filesIn(shoot);
    files.forEach((name, content) {
      expect(now[name], content, reason: '$name was only to be copied');
    });
  }

  Set<String> failedIn(List<FileFailure> failures) =>
      {for (final failure in failures) relative(shoot, failure.path)};

  // ---- Files ---------------------------------------------------------------

  bool isEdits(String name) => p.extension(name) == '.xmp';

  String nameOf(Directory folder) =>
      folder == other ? 'other' : relative(shoot, folder.path);

  Files filesIn(Directory folder) {
    if (!folder.existsSync()) return {};
    // Decisions go with the photos, also into the folder of the copies.
    final files = treeOf(folder)
      ..removeWhere((name, _) => p.basename(name) == cullSessionFileName);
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
