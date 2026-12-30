import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/state/cull_controller.dart';
import 'package:photo_sorter/state/export_controller.dart';
import 'package:photo_sorter/state/sort_controller.dart';

import 'state_support.dart';

void main() {
  late ProviderContainer app;
  late Directory shoot;
  late Directory selects;

  ExportUiState now() => app.read(exportControllerProvider);
  ExportController export() => app.read(exportControllerProvider.notifier);

  Future<void> run([Directory? destination]) => export().run(
        folder: shoot.path,
        destination: (destination ?? selects).path,
        includeJpgs: true,
        includeSidecars: true,
      );

  /// Calls [then] with the first photo that is copied from now on.
  void atFirstPhoto(void Function() then) {
    late final ProviderSubscription<ExportUiState> subscription;
    subscription = app.listen(exportControllerProvider, (_, next) {
      if (next.progress == null) return;
      subscription.close();
      then();
    });
  }

  setUp(() async {
    shoot = tempFolder();
    selects = tempFolder();
    app = await startApp();
    for (var i = 1; i <= 5; i++) {
      put(shoot, 'IMG_$i.ARW');
      put(shoot, 'IMG_$i.JPG');
    }
    put(shoot, 'cull_session.json', '{"IMG_1":"keep","IMG_2":"skip"}');
    await app.read(cullControllerProvider.notifier).openFolder(shoot.path);
  });

  test('copies the kept photos, as they are decided on by now', () async {
    final cull = app.read(cullControllerProvider.notifier);
    await cull.setFlagAt(3, CullFlag.keep);
    final before = treeOf(shoot);
    final running = run();
    expect(now().phase, ExportPhase.running);
    // Neither does what is under way go out of sight, nor does it run twice.
    export().reset();
    expect(now().phase, ExportPhase.running);
    await run(shoot);
    await running;
    expect(now().phase, ExportPhase.done);
    expect(now().result!.copied, 4);
    expect(
      namesIn(selects),
      ['IMG_1.ARW', 'IMG_1.JPG', 'IMG_4.ARW', 'IMG_4.JPG'],
    );
    expect(treeOf(shoot), before);

    export().reset();
    expect(now().phase, ExportPhase.idle);
    expect(now().result, isNull);
  });

  test('stops when asked to, and only then', () async {
    atFirstPhoto(export().cancel);
    await app
        .read(cullControllerProvider.notifier)
        .setFlagAt(3, CullFlag.keep);
    await run();
    expect(now().result!.cancelled, isTrue);
    expect(namesIn(selects), hasLength(lessThan(4)));

    await run();
    expect(now().result!.cancelled, isFalse);
    expect(namesIn(selects), hasLength(4));
  });

  test('says in plain words that a folder can’t be used', () async {
    final file = put(selects, 'a file');
    await run(Directory(p.join(file.path, 'Selects')));
    expect(now().phase, ExportPhase.error);
    expect(
      now().message,
      'Nothing was exported. “Selects” can’t be used. It may have been moved, '
      'or its drive may be disconnected.',
    );
  });

  test('leaves photos alone that are on the move, but not those being copied',
      () async {
    final sort = app.read(sortControllerProvider.notifier);
    await sort.setInput(shoot.path);
    final sorting = sort.start();
    await run();
    await sorting;
    expect(
      now().message,
      'Nothing was exported. The photos in “${p.basename(shoot.path)}” are '
      'being moved right now. Try again when that is done.',
    );
    expect(namesIn(selects), isEmpty);

    // By now they are elsewhere, and Review knows where.
    await until(() => !app.read(cullControllerProvider).loading);
    await sort.setInput(p.join(shoot.path, 'RAW'));
    final picking = sort.pickOutput();
    folderWindowOf(app).choose(tempFolder().path);
    await picking;
    final copying = sort.start();
    expect(app.read(sortControllerProvider).busy, isTrue);
    await run();
    await copying;
    expect(now().result!.copied, 2);
    expect(now().result!.failures, isEmpty);
    expect(namesIn(selects), ['IMG_1.ARW', 'IMG_1.JPG']);
  });

  test('copies nothing of a folder that has given way to another', () async {
    final cull = app.read(cullControllerProvider.notifier);
    final other = tempFolder();
    put(other, 'B_1.JPG');
    put(other, 'cull_session.json', '{"B_1":"keep"}');
    // Before and while it is read. Either way, it counts from now on.
    for (final isRead in [true, false]) {
      await cull.openFolder(shoot.path);
      final opening = cull.openFolder(other.path);
      if (isRead) await opening;
      await run();
      expect(app.read(cullControllerProvider).dir!.path, other.path);
      expect(now().phase, ExportPhase.error);
      expect(
        now().message,
        'Nothing was exported. Another folder, “${p.basename(other.path)}”, '
        'has been opened in the meantime.',
      );
      expect(namesIn(selects), isEmpty);
      await opening;
    }

    // One that can’t be opened has not taken its place.
    await cull.openFolder(shoot.path);
    final failing = cull.openFolder(p.join(other.path, 'gone'));
    await run();
    await failing;
    expect(now().result!.copied, 2);
  });

  test('copies nothing of another card that is in the same place', () async {
    final cardA = shoot.renameSync('${shoot.path}_A');
    addTearDown(() => cardA.deleteSync(recursive: true));
    put(shoot, 'IMG_1.ARW', 'photo 1 of another camera');
    await run();
    expect(now().phase, ExportPhase.error);
    expect(
      now().message,
      'Nothing was exported. Other photos are in the place of '
      '“${p.basename(shoot.path)}” now. Read the folder again to see them.',
    );
    expect(namesIn(selects), isEmpty);

    await app.read(cullControllerProvider.notifier).reload();
    await app
        .read(cullControllerProvider.notifier)
        .setFlagAt(0, CullFlag.keep);
    await run();
    expect(treeOf(selects), {'IMG_1.ARW': 'photo 1 of another camera'});
  });

  test('waits until Review knows where a sort has put the photos', () async {
    final sort = app.read(sortControllerProvider.notifier);
    for (var i = 6; i <= 300; i++) {
      put(shoot, 'IMG_$i.ARW');
    }
    await sort.setInput(shoot.path);
    final over = until(
      () => app.read(sortControllerProvider).phase == SortPhase.done,
    );
    final sorting = sort.start();
    await over;
    await run();
    await sorting;
    expect(now().result!.failures, isEmpty);
    expect(namesIn(selects), ['IMG_1.ARW', 'IMG_1.JPG']);

    // A folder that is read again for another reason is still the same, too.
    final reading = app.read(cullControllerProvider.notifier).reload();
    await run();
    await reading;
    expect(now().result!.alreadyThere, 2);
  });

  test('says how many photos it was about, whatever is open by then', () async {
    final other = tempFolder();
    put(other, 'B_1.JPG');
    final cull = app.read(cullControllerProvider.notifier);
    await cull.setFlagAt(3, CullFlag.keep);
    late final Future<void> opening;
    atFirstPhoto(() => opening = cull.openFolder(other.path));
    await run();
    await opening;
    expect(app.read(cullControllerProvider).keptCount, 0);
    expect(now().photos, 2);
    expect(now().result!.copied, 4);
  });

  test('does not double the photos in the folder that is reviewed', () async {
    final raws = Directory(p.join(shoot.path, 'RAW'))..createSync();
    final before = treeOf(shoot);
    final link = linkOrSkip(p.join(selects.path, 'link'), shoot.path);
    for (final folder in [shoot, raws, if (link != null) Directory(link.path)]) {
      await run(folder);
      expect(now().phase, ExportPhase.error, reason: folder.path);
      expect(
        now().message,
        'Nothing was exported. You are reviewing the photos in '
        '“${p.basename(folder.path)}” right now. Choose another folder for the '
        'copies.',
      );
      expect(treeOf(shoot), before);
    }

    // Review does not look any deeper.
    final within = Directory(p.join(shoot.path, 'Selects'))..createSync();
    await run(within);
    expect(now().result!.copied, 2);
  });
}
