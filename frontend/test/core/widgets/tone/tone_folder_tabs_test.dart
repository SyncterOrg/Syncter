import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_folder_tabs.dart';

void main() {
  /// The tabs over a list that names the open folder, as both pages use them.
  Future<List<int>> pump(
    WidgetTester tester, {
    required List<String> names,
    required int open,
    double width = 390,
    double textScale = 1,
    bool reducedMotion = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 700);
    addTearDown(tester.view.reset);
    final picked = <int>[];
    var now = open;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 700),
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reducedMotion,
          ),
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                final siblings = SiblingFolders(
                  parent: '/',
                  names: names,
                  open: now,
                );
                void select(int index) {
                  picked.add(index);
                  setState(() => now = index);
                }

                return Column(
                  children: [
                    ToneFolderTabs(
                      siblings: siblings,
                      onSelect: select,
                      gutter: 24,
                    ),
                    Expanded(
                      child: ToneFolderSwipe(
                        folder: names[now],
                        siblings: siblings,
                        onSelect: select,
                        child: Center(child: Text('in ${names[now]}')),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return picked;
  }

  testWidgets('a tap opens another folder, not the open one', (tester) async {
    final semantics = tester.ensureSemantics();
    final picked = await pump(tester, names: ['a', 'b', 'c'], open: 1);
    expect(
      tester.getSemantics(find.widgetWithText(Tab, 'b')),
      isSemantics(isSelected: true, hasTapAction: true),
    );
    expect(
      tester.getSize(find.widgetWithText(Tab, 'b')).height,
      greaterThanOrEqualTo(44),
    );
    await tester.tap(find.text('b'));
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
    await tester.tap(find.text('c'));
    await tester.pumpAndSettle();
    expect(picked, [2]);
    expect(find.text('in c'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a swipe goes to the folder on that side and stops at the end', (
    tester,
  ) async {
    final picked = await pump(tester, names: ['a', 'b', 'c'], open: 1);
    Future<void> drag(double dx) async {
      await tester.timedDrag(
        find.textContaining('in '),
        Offset(dx, 0),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
    }

    await drag(-40);
    expect(picked, isEmpty, reason: 'too short');
    await drag(-120);
    expect(picked, [2]);
    await drag(-120);
    expect(picked, [2], reason: 'c is the last one');
    await tester.fling(find.text('in c'), const Offset(80, 0), 800);
    await tester.pumpAndSettle();
    expect(picked, [2, 1]);
  });

  testWidgets('the next folder comes in from its side, or at once', (
    tester,
  ) async {
    for (final reducedMotion in [false, true]) {
      await pump(
        tester,
        names: ['a', 'b'],
        open: 0,
        reducedMotion: reducedMotion,
      );
      await tester.tap(find.text('b'));
      await tester.pump();
      final start = tester.getCenter(find.text('in b')).dx;
      await tester.pumpAndSettle();
      final end = tester.getCenter(find.text('in b')).dx;
      expect(start - end, reducedMotion ? 0 : 24);
    }
  });

  testWidgets('thousands of folders give the right one', (tester) async {
    final picked = await pump(
      tester,
      names: [for (var i = 0; i < 5000; i++) 'n$i'],
      open: 3000,
    );
    expect(find.byType(Tab).evaluate().length, 201);
    await tester.tap(find.text('n3001'));
    await tester.pumpAndSettle();
    expect(picked, [3001]);
    await tester.tap(find.text('n3000'));
    await tester.pumpAndSettle();
    expect(picked, [3001, 3000]);
  });

  testWidgets('long names fit on 320 px with 1.3x text', (tester) async {
    await pump(
      tester,
      names: ['A folder with a very long name from a camera', 'Short'],
      open: 0,
      width: 320,
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
  });
}
