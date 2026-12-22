import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:photo_sorter/ui/sort/folder_drawing.dart';
import 'package:photo_sorter/ui/theme.dart';

void main() {
  group('FrameGrid', () {
    test('has a place for every photo, all of them on the sheet', () {
      for (final width in [237.0, 300.0, 501.5, 660.0]) {
        for (final height in [48.0, 56.0, 110.0]) {
          final area = Size(width, height);
          for (var count = 0; count < 30000; count += 1 + count ~/ 7) {
            final grid = FrameGrid.fit(count, area);
            final frames = grid.framesFor(count);
            final reason = '$count photos on $area';
            expect(
              frames * grid.photosPerFrame,
              greaterThanOrEqualTo(count),
              reason: reason,
            );
            for (final i in {0, grid.columns - 1, frames - 1}) {
              if (i < 0 || i >= frames) continue;
              final frame = grid.rectOf(i);
              expect(frame.right, lessThanOrEqualTo(width), reason: reason);
              expect(frame.bottom, lessThanOrEqualTo(height), reason: reason);
            }
          }
        }
      }
    });

    test('keeps frames apart and on whole pixels', () {
      for (final count in [3, 44, 405, 2100, 9000]) {
        final grid = FrameGrid.fit(count, const Size(501.5, 110));
        for (var i = 1; i < grid.columns; i++) {
          final frame = grid.rectOf(i);
          expect(frame.left, greaterThan(grid.rectOf(i - 1).right));
          expect(frame.left % 1, 0);
          expect(frame.width % 1, 0);
        }
      }
    });

    test('shows each photo as long as there is room', () {
      const area = Size(500, 100);
      expect(FrameGrid.fit(44, area).photosPerFrame, 1);
      expect(FrameGrid.fit(4000, area).photosPerFrame, 1);
      expect(FrameGrid.fit(5000, area).photosPerFrame, 2);
      expect(FrameGrid.fit(20000, area).photosPerFrame, 5);
    });
  });

  Future<void> pumpDrawing(
    WidgetTester tester,
    Map<String, FolderFill?> subfolders,
  ) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Center(
            child: SizedBox(
              width: 560,
              child: FolderDrawing(
                name: 'Coast and forest',
                subfolders: subfolders,
                staying: '2 other files stay here',
                sheetHeight: 100,
              ),
            ),
          ),
        ),
      );

  final frames = find.descendant(
    of: find.byType(TweenAnimationBuilder<double>),
    matching: find.byType(CustomPaint),
  );

  testWidgets('frames are empty before the sort and filled after it',
      (tester) async {
    await pumpDrawing(tester, {'RAW': const FolderFill.planned(44)});
    expect(frames, isNot(paints..path()..path()));

    await pumpDrawing(
      tester,
      {'RAW': const FolderFill.sorted(44, there: 44)},
    );
    await tester.pumpAndSettle();
    expect(frames, paints..path()..path(color: AppColors.inkMuted));
    expect(frames, isNot(paints..path()..path()..path()));
  });

  testWidgets('one photo that needs a look shows among thousands',
      (tester) async {
    await pumpDrawing(
      tester,
      {'RAW': const FolderFill.sorted(20000, there: 19999, held: 1)},
    );
    await tester.pumpAndSettle();
    expect(find.text('Each frame stands for 5 photos'), findsOneWidget);
    expect(
      frames,
      paints
        ..path()
        ..path(color: AppColors.inkMuted)
        ..path(color: AppColors.sun),
    );
  });

  testWidgets('nothing moves when the count comes in', (tester) async {
    List<double> places() => [
          for (final text in ['RAW', 'JPG', '2 other files stay here'])
            tester.getTopLeft(find.text(text)).dy,
        ];
    await pumpDrawing(tester, const {'RAW': null, 'JPG': null});
    final counting = places();
    await pumpDrawing(tester, const {
      'RAW': FolderFill.planned(405),
      'JPG': FolderFill.planned(3),
    });
    expect(places(), counting);
  });

  testWidgets('tells a screen reader what the frames tell the eye',
      (tester) async {
    await pumpDrawing(tester, const {
      'RAW': FolderFill.planned(44, arriving: Arriving.some),
      'JPG': FolderFill.planned(1),
    });
    expect(find.bySemanticsLabel('RAW, up to 44 photos'), findsOneWidget);
    expect(find.bySemanticsLabel('JPG, 1 photo'), findsOneWidget);

    await pumpDrawing(tester, const {
      'RAW': FolderFill.planned(44, arriving: Arriving.none),
      'JPG': FolderFill.planned(0, arriving: Arriving.none),
    });
    expect(find.bySemanticsLabel('RAW, 44 photos to compare'), findsOneWidget);
    expect(find.bySemanticsLabel('JPG, 0 photos'), findsOneWidget);

    await pumpDrawing(tester, const {
      'RAW': FolderFill.sorted(44, there: 39, held: 5),
    });
    expect(find.bySemanticsLabel('RAW, 39 of 44 photos'), findsOneWidget);
  });
}
