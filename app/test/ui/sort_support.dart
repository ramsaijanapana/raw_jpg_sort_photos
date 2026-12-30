import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ObjectKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:photo_sorter/core/models.dart';
import 'package:photo_sorter/main.dart';
import 'package:photo_sorter/services/file_pick_service.dart';
import 'package:photo_sorter/services/folder_access_service.dart';
import 'package:photo_sorter/services/prefs_service.dart';
import 'package:photo_sorter/state/sort_controller.dart';

// ---------------------------------------------------------------------------
// The app under test
// ---------------------------------------------------------------------------

/// Loads the app's typefaces. Without them every letter is a square as wide as
/// it is high, and nothing can be said about what fits.
Future<void> loadAppFonts() async {
  const families = {
    'Barlow': ['Barlow-Regular', 'Barlow-Medium', 'Barlow-SemiBold'],
    'Barlow Semi Condensed': [
      'BarlowSemiCondensed-Medium',
      'BarlowSemiCondensed-SemiBold',
    ],
  };
  for (final MapEntry(key: family, value: files) in families.entries) {
    final loader = FontLoader(family);
    for (final file in files) {
      final bytes = File('assets/fonts/$file.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

/// Makes the window [size] large, in logical pixels.
void resizeWindow(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

/// Shows the whole app. With [sort], a [FakeSortController] in that state takes
/// the place of the real one. [folders] are what the person picks, one after
/// the other.
Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  Size size = const Size(1100, 760),
  SortUiState? sort,
  FolderAccessService Function(PrefsService prefs)? access,
  List<String> folders = const [],
  List<Override> overrides = const [],
}) async {
  resizeWindow(tester, size);
  SharedPreferences.setMockInitialValues({});
  final prefs = PrefsService(await SharedPreferences.getInstance());
  final container = ProviderContainer(
    overrides: [
      prefsServiceProvider.overrideWithValue(prefs),
      if (sort != null)
        sortControllerProvider.overrideWith(() => FakeSortController(sort)),
      if (access != null)
        folderAccessProvider.overrideWithValue(access(prefs)),
      filePickServiceProvider.overrideWithValue(_FakePicker(folders)),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      // A test that starts the app twice gets nothing of the first one.
      key: ObjectKey(container),
      container: container,
      child: const PhotoSorterApp(),
    ),
  );
  await tester.pump();
  return container;
}

/// Lets the real file work behind the screen go on until [isTrue], for as long
/// as a busy computer may need.
Future<void> waitFor(WidgetTester tester, bool Function() isTrue) async {
  await tester.runAsync(() async {
    final patience = Stopwatch()..start();
    while (!isTrue()) {
      if (patience.elapsed > const Duration(seconds: 10)) {
        fail('Waited too long');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 20));
    }
  });
}

class _FakePicker extends FilePickService {
  _FakePicker(List<String> folders) : _folders = folders.iterator;

  final Iterator<String> _folders;

  @override
  Future<PickResult> pickDirectory({String? title}) async =>
      (path: _folders.moveNext() ? _folders.current : null, warning: null);
}

/// Shows any state it is given and writes down what the screen asks for,
/// without doing it.
class FakeSortController extends SortController {
  FakeSortController(this._initial);

  final SortUiState _initial;
  final asked = <String>[];

  void show(SortUiState next) => state = next;

  @override
  SortUiState build() => _initial;

  @override
  Future<void> pickInput() async => asked.add('pickInput');

  @override
  Future<void> dropInput(String path) async => asked.add('dropInput $path');

  @override
  Future<void> setInput(String path) async => asked.add('setInput $path');

  @override
  Future<void> pickOutput() async => asked.add('pickOutput');

  @override
  void clearOutput() => asked.add('clearOutput');

  @override
  void setIncludeSidecars(bool value) => asked.add('setIncludeSidecars $value');

  @override
  void setOnConflict(ConflictPolicy policy) =>
      asked.add('setOnConflict ${policy.name}');

  @override
  Future<void> refresh() async => asked.add('refresh');

  @override
  void dismissNotice() => asked.add('dismissNotice');

  @override
  Future<void> start({
    ConflictPolicy? onConflict,
    bool? includeSidecars,
  }) async =>
      asked.add([
        'start',
        if (onConflict != null) 'with ${onConflict.name}',
        if (includeSidecars != null) 'edits $includeSidecars',
      ].join(' '));

  @override
  void cancel() => asked.add('cancel');

  @override
  Future<void> undo() async => asked.add('undo');

  @override
  void startOver() => asked.add('startOver');
}

FakeSortController fakeSortOf(ProviderContainer container) =>
    container.read(sortControllerProvider.notifier) as FakeSortController;

// ---------------------------------------------------------------------------
// Situations
// ---------------------------------------------------------------------------

const shoot = '/home/anna/Pictures/2024/Coast and forest';
const backup = '/media/anna/Backup drive/Photos';

/// 86 photos, 2 of them with edits.
const plan86 = SortPlan(
  rawCount: 44,
  jpgCount: 42,
  sidecarCount: 2,
  otherCount: 2,
  totalBytes: 142900000,
);

String raw(int i) => '$shoot/DSC0${4207 + i}.ARW';
String jpg(int i) => '$shoot/DSC0${4207 + i}.JPG';

List<FileMove> movesOf(int count) => [
      for (var i = 0; i < count; i++)
        FileMove(from: raw(i), to: '$shoot/RAW/DSC0${4207 + i}.ARW'),
    ];

/// The 86 photos of [plan86], moved.
SortResult get allMoved => SortResult(
      rawCount: 44,
      jpgCount: 42,
      skipped: 0,
      moved: true,
      outputPath: shoot,
      sidecarCount: 2,
      moves: movesOf(88),
      total: 86,
    );

/// 23 of the 86 photos moved.
SortResult get stopped => SortResult(
      rawCount: 12,
      jpgCount: 11,
      skipped: 0,
      moved: true,
      outputPath: shoot,
      cancelled: true,
      moves: movesOf(23),
      total: 86,
    );

const _notDirectly = 'This folder can’t be read directly. Choose one stored on '
    'this device or on a connected drive.';

/// The decisions made in Review could not follow their photos.
const lostDecisions = FileFailure(
  path: '$shoot/cull_session.json',
  reason: 'The saved decisions for this folder were damaged, but 40 decisions '
      'were recovered. The damaged file was kept as cull_session.damaged.json.',
);

/// A sort in which everything that can go wrong did.
SortResult get troubled => SortResult(
      rawCount: 38,
      jpgCount: 37,
      skipped: 9,
      moved: true,
      outputPath: shoot,
      sidecarCount: 2,
      renamed: 3,
      moves: movesOf(77),
      total: 86,
      conflicts: [raw(0), jpg(0), raw(4), jpg(4), raw(5), jpg(5), raw(9)],
      failures: [
        FileFailure(path: raw(12), reason: 'The file can’t be read'),
        FileFailure(path: jpg(20), reason: 'Another app is using this file'),
        lostDecisions,
      ],
    );

/// Every phase of the Sort screen, in all the versions that look different.
final situations = <String, SortUiState>{
  'nothing chosen': const SortUiState(),
  'a folder that cannot be used': const SortUiState(notice: _notDirectly),
  'counting': const SortUiState(inputPath: shoot, planning: true),
  'ready to move': const SortUiState(inputPath: shoot, plan: plan86),
  'ready to copy':
      const SortUiState(inputPath: shoot, outputPath: backup, plan: plan86),
  'ready with taken names': const SortUiState(
    inputPath: '/Volumes/A drive with quite a long name/2024-09-12 Wedding of '
        'Alexandra and Maximilian at the old lighthouse, second photographer',
    outputPath: '/Volumes/Backup of the last ten years/2024-09-12 Wedding of '
        'Alexandra and Maximilian, second photographer copy',
    plan: SortPlan(
      rawCount: 12044,
      jpgCount: 12042,
      sidecarCount: 1204,
      otherCount: 12,
      nameClashes: 1310,
      totalBytes: 642900000000,
      alreadySorted: 4012,
    ),
    onConflict: ConflictPolicy.keepBoth,
  ),
  'ready to compare': const SortUiState(
    inputPath: shoot,
    outputPath: backup,
    plan: SortPlan(
      rawCount: 44,
      jpgCount: 42,
      nameClashes: 86,
      totalBytes: 142900000,
      alreadySorted: 86,
    ),
  ),
  'already sorted': const SortUiState(
    inputPath: shoot,
    plan: SortPlan(alreadySorted: 86, otherCount: 2),
  ),
  'no photos':
      const SortUiState(inputPath: shoot, plan: SortPlan(otherCount: 12)),
  'unreadable': const SortUiState(
    phase: SortPhase.error,
    inputPath: shoot,
    message: 'This folder can’t be read. It may have been moved, or its drive '
        'may be disconnected.',
  ),
  'the drive for the copies gone': const SortUiState(
    phase: SortPhase.error,
    inputPath: shoot,
    outputPath: backup,
    message: '“Photos” can’t be used. It may have been moved, or its drive '
        'may be disconnected.',
  ),
  'another folder that cannot be used': const SortUiState(
    inputPath: shoot,
    plan: plan86,
    notice: _notDirectly,
  ),
  'getting ready': const SortUiState(
    phase: SortPhase.sorting,
    inputPath: shoot,
    plan: plan86,
  ),
  'sorting': const SortUiState(
    phase: SortPhase.sorting,
    inputPath: shoot,
    plan: plan86,
    progress: SortProgress(
      current: 23,
      total: 86,
      fileName: 'DSC04218.ARW',
      rawsDone: 11,
      jpgsDone: 11,
    ),
  ),
  'moved': SortUiState(
    phase: SortPhase.done,
    inputPath: shoot,
    plan: plan86,
    result: allMoved,
  ),
  'copied': const SortUiState(
    phase: SortPhase.done,
    inputPath: shoot,
    outputPath: backup,
    plan: plan86,
    result: SortResult(
      rawCount: 44,
      jpgCount: 42,
      skipped: 0,
      moved: false,
      outputPath: backup,
      sidecarCount: 2,
      total: 86,
    ),
  ),
  'with trouble': SortUiState(
    phase: SortPhase.done,
    inputPath: shoot,
    plan: plan86,
    result: troubled,
  ),
  'nothing got through': SortUiState(
    phase: SortPhase.done,
    inputPath: shoot,
    outputPath: backup,
    plan: plan86,
    result: SortResult(
      rawCount: 0,
      jpgCount: 0,
      skipped: 0,
      moved: false,
      outputPath: backup,
      total: 86,
      failures: [
        for (var i = 0; i < 86; i++)
          FileFailure(
            path: raw(i),
            reason: 'The drive took too long to answer',
          ),
      ],
    ),
  ),
  'stopped': SortUiState(
    phase: SortPhase.cancelled,
    inputPath: shoot,
    plan: plan86,
    result: stopped,
  ),
  'disk full': SortUiState(
    phase: SortPhase.done,
    inputPath: shoot,
    outputPath: backup,
    plan: plan86,
    result: SortResult(
      rawCount: 20,
      jpgCount: 20,
      skipped: 0,
      moved: false,
      outputPath: backup,
      total: 86,
      failures: [FileFailure(path: raw(20), reason: 'The disk is full')],
      stoppedReason: 'The disk is full. Free some space, then start again. '
          'What is already there will not be copied twice.',
    ),
  ),
  'carrying on': SortUiState(
    phase: SortPhase.sorting,
    inputPath: shoot,
    plan: plan86,
    result: stopped,
    progress: const SortProgress(
      current: 9,
      total: 63,
      fileName: 'DSC04238.ARW',
      rawsDone: 4,
      jpgsDone: 4,
    ),
  ),
  'a bad drop after sorting': SortUiState(
    phase: SortPhase.done,
    inputPath: shoot,
    plan: plan86,
    result: allMoved,
    notice: _notDirectly,
  ),
  'taking it back': SortUiState(
    phase: SortPhase.undoing,
    inputPath: shoot,
    plan: plan86,
    result: allMoved,
    progress: const SortProgress(
      current: 31,
      total: 88,
      fileName: 'DSC04222.JPG',
      rawsDone: 15,
      jpgsDone: 14,
    ),
  ),
  'taken back': const SortUiState(
    phase: SortPhase.undone,
    inputPath: shoot,
    plan: plan86,
    undo: UndoResult(restored: 88),
  ),
  'partly taken back': SortUiState(
    phase: SortPhase.undone,
    inputPath: shoot,
    plan: plan86,
    undo: UndoResult(
      restored: 86,
      failures: [
        FileFailure(
          path: raw(3),
          reason: 'Another file has taken its old place',
        ),
        FileFailure(
          path: jpg(3),
          reason: 'Another file has taken its old place',
        ),
        lostDecisions,
      ],
    ),
  ),
};

// ---------------------------------------------------------------------------
// Drag and drop
// ---------------------------------------------------------------------------

// What the plugin hears from the system, in the form that works on all of them.

Future<void> _sendDropEvent(WidgetTester tester, String method, Object? args) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'desktop_drop',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );

/// Drags something over the window, to [at].
Future<void> dragOver(WidgetTester tester, Offset at) =>
    _sendDropEvent(tester, 'updated', [at.dx, at.dy]);

/// Drags it out of the window again.
Future<void> dragAway(WidgetTester tester) =>
    _sendDropEvent(tester, 'exited', null);

/// Drops the file or folder at [path] on the window and waits until whoever
/// takes it had time to look at it.
Future<void> dropPath(WidgetTester tester, String path, Offset at) async {
  await tester.runAsync(() async {
    await dragOver(tester, at);
    await _sendDropEvent(tester, 'performOperation', [path]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await tester.pump();
}
