import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/features/connections/presentation/connect_screen.dart';
import 'package:syncter/src/features/setup/presentation/setup_screen.dart';

import '../../../support/text_fit.dart';

/// Whether keyboard focus sits on or inside the widget [row] points at.
bool rowHasFocus(WidgetTester tester, Finder row) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final rowElement = tester.element(row);
  if (identical(context, rowElement)) return true;
  var found = false;
  (context as Element).visitAncestorElements((element) {
    if (identical(element, rowElement)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// F-15: every onboarding row on the first-run flow is one tappable target
/// with a semantics button role and keyboard activation (Enter and Space).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  const rows = [
    'This device',
    'Cloud or remote storage',
    'Connect an existing backup',
  ];

  Future<void> pumpSetup(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const SetupScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  Finder rowFinder(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(ToneListRow));

  /// Tabs until the row owns keyboard focus, then returns.
  Future<void> focusRow(WidgetTester tester, Finder row) async {
    for (var i = 0; i < 12; i++) {
      if (rowHasFocus(tester, row)) return;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    fail('the row never received keyboard focus');
  }

  /// The destination each row opens, and the widget that closes it again.
  Future<void> assertActivated(WidgetTester tester, String title) async {
    await tester.pumpAndSettle();
    switch (title) {
      case 'This device':
        expect(
          find.text('Create backup location'),
          findsOneWidget,
          reason: 'the local setup sheet must open',
        );
        await tester.tap(find.byTooltip('Close'));
      case 'Cloud or remote storage':
        expect(
          find.byType(ConnectScreen),
          findsOneWidget,
          reason: 'the connect screen must be pushed',
        );
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      case 'Connect an existing backup':
        expect(
          find.text('Connect backup location'),
          findsOneWidget,
          reason: 'the connect setup sheet must open',
        );
        await tester.tap(find.byTooltip('Close'));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('each row is one named button in the semantics tree', (
    tester,
  ) async {
    await pumpSetup(tester);
    final semantics = tester.ensureSemantics();
    try {
      for (final title in rows) {
        final row = rowFinder(title);
        expect(row, findsOneWidget, reason: '$title row must exist');

        // One tappable target: a single InkWell under the row.
        expect(
          find.descendant(of: row, matching: find.byType(InkWell)),
          findsOneWidget,
          reason: '$title must be one tappable target',
        );

        // One semantics node carries the label, the button role and the tap.
        final label = find.bySemanticsLabel(title);
        expect(
          label,
          findsOneWidget,
          reason: '$title must be announced exactly once',
        );
        final data = tester.getSemantics(label).getSemanticsData();
        expect(
          data.flagsCollection.isButton,
          isTrue,
          reason: '$title must carry the button role',
        );
        expect(
          data.hasAction(SemanticsAction.tap),
          isTrue,
          reason: '$title must carry the tap action',
        );
      }
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('tapping each row activates it', (tester) async {
    await pumpSetup(tester);
    for (final title in rows) {
      await tester.tap(find.text(title));
      await assertActivated(tester, title);
    }
  });

  testWidgets('Enter activates each focused row', (tester) async {
    await pumpSetup(tester);
    for (final title in rows) {
      await focusRow(tester, rowFinder(title));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await assertActivated(tester, title);
    }
  });

  testWidgets('Space activates each focused row', (tester) async {
    await pumpSetup(tester);
    for (final title in rows) {
      await focusRow(tester, rowFinder(title));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await assertActivated(tester, title);
    }
  });
}
