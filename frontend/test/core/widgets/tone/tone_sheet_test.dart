import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

Future<void> _pumpHost(
  WidgetTester tester,
  Size size, {
  required Future<void> Function(BuildContext context) open,
}) async {
  await _setSize(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: Brightness.dark,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => open(context),
              child: const Text('open-sheet'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open-sheet'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('showToneSheet is a 28 px bottom sheet at 390 px', (
    tester,
  ) async {
    await _pumpHost(
      tester,
      const Size(390, 844),
      open: (context) => showToneSheet<void>(
        context,
        title: 'Rename backup',
        subtitle: 'Only this app shows the name.',
        builder: (_) => const Text('sheet-body'),
      ),
    );

    expect(find.byKey(toneSheetKey), findsOneWidget);
    expect(find.byKey(toneSidePanelKey), findsNothing);
    expect(find.text('Rename backup'), findsOneWidget);
    expect(find.text('Only this app shows the name.'), findsOneWidget);
    expect(find.text('sheet-body'), findsOneWidget);
    expect(tester.getSize(find.byKey(toneSheetKey)).width, 390);
    final container = tester.widget<Container>(find.byKey(toneSheetKey));
    final decoration = container.decoration! as BoxDecoration;
    expect(
      decoration.borderRadius,
      const BorderRadius.vertical(top: Radius.circular(ToneRadius.sheet)),
    );
    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets('showToneSheet is a 440 px side panel at 1440 px', (
    tester,
  ) async {
    await _pumpHost(
      tester,
      const Size(1440, 900),
      open: (context) => showToneSheet<void>(
        context,
        title: 'Rename backup',
        subtitle: 'Only this app shows the name.',
        builder: (_) => const Text('panel-body'),
      ),
    );

    expect(find.byKey(toneSidePanelKey), findsOneWidget);
    expect(find.byKey(toneSheetKey), findsNothing);
    expect(find.text('panel-body'), findsOneWidget);
    expect(tester.getSize(find.byKey(toneSidePanelKey)).width, 440);
    expect(find.byTooltip('Close'), findsOneWidget);
    // The close button sits at the panel's right edge, not beside the title.
    final panelRight = tester.getTopRight(find.byKey(toneSidePanelKey)).dx;
    final closeRight = tester.getTopRight(find.byTooltip('Close')).dx;
    expect(panelRight - closeRight, lessThan(24));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSidePanelKey), findsNothing);
  });

  testWidgets('phone D-44/D-45 sheets draw a title-row Close that pops', (
    tester,
  ) async {
    await _pumpHost(
      tester,
      const Size(390, 844),
      open: (context) => showToneSheet<void>(
        context,
        title: 'Connect Google Drive',
        showClose: true,
        builder: (_) => const Text('sheet-body'),
      ),
    );

    expect(find.text('Close'), findsOneWidget);
    final sheetRight = tester.getTopRight(find.byKey(toneSheetKey)).dx;
    final closeRight = tester.getTopRight(find.text('Close')).dx;
    expect(sheetRight - closeRight, lessThan(40));
    final titleTop = tester.getTopLeft(find.text('Connect Google Drive')).dy;
    final closeTop = tester.getTopLeft(find.text('Close')).dy;
    expect(closeTop - titleTop, inInclusiveRange(2, 6));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSheetKey), findsNothing);
  });

  testWidgets('phone sheets without showClose draw no Close action', (
    tester,
  ) async {
    await _pumpHost(
      tester,
      const Size(390, 844),
      open: (context) => showToneSheet<void>(
        context,
        title: 'Rename backup',
        builder: (_) => const Text('sheet-body'),
      ),
    );
    expect(find.text('Close'), findsNothing);
  });

  testWidgets('showReviewSheet resolves commit and cancel', (tester) async {
    bool? committed;
    await _pumpHost(
      tester,
      const Size(390, 844),
      open: (context) async {
        committed = await showReviewSheet(
          context,
          title: 'Recover this backup?',
          subtitle: 'Files go to a new folder.',
          rows: const [
            ToneReviewRow('Version', 'Today, 09:41'),
            ToneReviewRow('To', 'Downloads/Photos', chevron: true),
          ],
          commitLabel: 'Recover files',
          commitIcon: 'rotate-ccw',
        );
      },
    );

    expect(find.text('Recover this backup?'), findsOneWidget);
    expect(find.text('Version'), findsOneWidget);
    expect(find.text('Today, 09:41'), findsOneWidget);
    await tester.tap(find.text('RECOVER FILES'));
    await tester.pumpAndSettle();
    expect(committed, isTrue);

    committed = null;
    await tester.tap(find.text('open-sheet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NOT NOW'));
    await tester.pumpAndSettle();
    expect(committed, isFalse);
  });
  for (final (width, sidePanel) in [(759.0, false), (760.0, true)]) {
    testWidgets('sheet breakpoint at 760: $width is sidePanel=$sidePanel', (
      tester,
    ) async {
      await _pumpHost(
        tester,
        Size(width, 844),
        open: (context) => showToneSheet<void>(
          context,
          title: 'Rename backup',
          builder: (_) => const Text('sheet-body'),
        ),
      );
      expect(
        find.byKey(toneSidePanelKey),
        sidePanel ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(toneSheetKey),
        sidePanel ? findsNothing : findsOneWidget,
      );
    });
  }
}
