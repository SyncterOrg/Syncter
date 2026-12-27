import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/tone/tone_hold_button.dart';

import '../../../support/hold.dart';

void main() {
  late int confirmed;
  setUp(() => confirmed = 0);

  Future<void> pump(WidgetTester tester, {double textScale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: ToneHoldButton(
              label: 'Recover and delete',
              icon: 'trash',
              onConfirmed: () => confirmed++,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a tap does nothing', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(ToneHoldButton));
    await tester.pumpAndSettle();
    expect(confirmed, 0);
  });

  testWidgets('letting go early cancels, and the next hold starts at zero', (
    tester,
  ) async {
    await pump(tester);
    final center = tester.getCenter(find.byType(ToneHoldButton));
    for (var i = 0; i < 2; i++) {
      final gesture = await tester.startGesture(center);
      await tester.pump();
      await tester.pump(toneHoldDuration - const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(confirmed, 0);
  });

  testWidgets('moving off the button cancels', (tester) async {
    await pump(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ToneHoldButton)),
    );
    await tester.pump();
    await gesture.moveBy(const Offset(0, 120));
    await tester.pump(toneHoldDuration);
    await tester.pump(toneHoldDuration);
    await gesture.up();
    expect(confirmed, 0);
  });

  testWidgets('a full hold confirms once', (tester) async {
    await pump(tester);
    await holdToConfirm(tester);
    await tester.pumpAndSettle();
    expect(confirmed, 1);
  });

  testWidgets('reduced motion keeps the full hold', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ToneHoldButton)),
    );
    await tester.pump();
    await tester.pump(toneHoldDuration ~/ 2);
    expect(confirmed, 0);
    await tester.pump(toneHoldDuration);
    expect(confirmed, 1);
    await gesture.up();
  });

  testWidgets('a held key confirms, a pressed key does not', (tester) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(confirmed, 0);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.pump(toneHoldDuration + const Duration(milliseconds: 20));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    expect(confirmed, 1);
  });

  testWidgets('a screen reader hears the action and acts on a tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    final node = tester.getSemantics(
      find.bySemanticsLabel('Recover and delete'),
    );
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    tester.semantics.tap(find.semantics.byLabel('Recover and delete'));
    expect(confirmed, 1);
    semantics.dispose();
  });

  testWidgets('the label fits at 320 px with 1.3x text', (tester) async {
    await pump(tester, textScale: 1.3);
    expect(tester.takeException(), isNull);
    for (final text in tester.renderObjectList<RenderBox>(
      find.text('HOLD TO RECOVER AND DELETE'),
    )) {
      expect(text.size.width, lessThanOrEqualTo(280));
    }
  });
}
