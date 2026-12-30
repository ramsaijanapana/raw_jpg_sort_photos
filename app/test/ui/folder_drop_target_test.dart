import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:photo_sorter/ui/widgets/folder_drop_target.dart';

import 'sort_support.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('drop_');
    addTearDown(() => tmp.deleteSync(recursive: true));
  });

  Future<List<String>> pumpTarget(
    WidgetTester tester, {
    bool enabled = true,
    List<String>? dropped,
  }) async {
    dropped ??= [];
    await tester.pumpWidget(
      MaterialApp(
        home: FolderDropTarget(
          message: 'Drop to sort this folder',
          enabled: enabled,
          onFolder: dropped.add,
          child: const SizedBox.expand(),
        ),
      ),
    );
    return dropped;
  }

  testWidgets('says what a drop will do while a folder hovers above it',
      (tester) async {
    await pumpTarget(tester);
    expect(find.text('Drop to sort this folder'), findsNothing);

    await dragOver(tester, const Offset(400, 300));
    await tester.pump();
    expect(find.text('Drop to sort this folder'), findsOneWidget);

    await dragAway(tester);
    await tester.pump();
    expect(find.text('Drop to sort this folder'), findsNothing);
  });

  testWidgets('a dropped file stands for the folder it is in', (tester) async {
    final photo = File(p.join(tmp.path, 'IMG_0001.ARW'))..writeAsBytesSync([1]);
    final dropped = await pumpTarget(tester);

    await dropPath(tester, photo.path, const Offset(400, 300));
    expect(dropped, [tmp.path]);

    await dropPath(tester, tmp.path, const Offset(400, 300));
    expect(dropped, [tmp.path, tmp.path]);
  });

  testWidgets('takes nothing while disabled', (tester) async {
    final dropped = await pumpTarget(tester, enabled: false);
    await dropPath(tester, tmp.path, const Offset(400, 300));
    expect(dropped, isEmpty);
  });

  testWidgets('can be disabled while a folder hovers above it',
      (tester) async {
    final dropped = await pumpTarget(tester);
    await dragOver(tester, const Offset(400, 300));
    await tester.pump();

    await pumpTarget(tester, enabled: false, dropped: dropped);
    expect(tester.takeException(), isNull);
    expect(find.text('Drop to sort this folder'), findsNothing);

    // Coming back must not show a folder that has long been let go of.
    await pumpTarget(tester, dropped: dropped);
    expect(tester.takeException(), isNull);
    expect(find.text('Drop to sort this folder'), findsNothing);
  });
}
