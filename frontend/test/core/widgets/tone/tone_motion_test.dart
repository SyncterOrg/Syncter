import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/theme/app_tokens.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';

Future<BuildContext> _pumpHost(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  Widget? home,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: Brightness.dark,
      ),
      home: home ?? const Scaffold(body: Center(child: Text('host'))),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

double _opacityAbove(WidgetTester tester, Finder child) {
  return tester
      .widget<Opacity>(
        find.ancestor(of: child, matching: find.byType(Opacity)).first,
      )
      .opacity;
}

void main() {
  testWidgets('a pressed button scales to 0.97 and springs back on release', (
    tester,
  ) async {
    await _pumpHost(
      tester,
      home: Scaffold(
        body: Center(
          child: ToneButton(label: 'Save', onPressed: () {}),
        ),
      ),
    );
    await tester.pump(AppMotion.standard);

    final scale = find.descendant(
      of: find.byType(ToneButton),
      matching: find.byType(AnimatedScale),
    );
    expect(tester.widget<AnimatedScale>(scale).scale, 1);

    final press = await tester.startGesture(
      tester.getCenter(find.byType(ToneButton)),
    );
    await tester.pump();
    await tester.pump(AppMotion.fast);
    expect(tester.widget<AnimatedScale>(scale).scale, closeTo(0.97, 0.001));
    expect(tester.widget<AnimatedScale>(scale).duration, AppMotion.fast);

    await press.up();
    await tester.pump();
    expect(tester.widget<AnimatedScale>(scale).duration, AppMotion.standard);
    await tester.pump(AppMotion.standard);
    expect(tester.widget<AnimatedScale>(scale).scale, 1);
  });

  testWidgets('a toast slides up and fades in over 240 ms', (tester) async {
    final context = await _pumpHost(tester);
    showToneToast(context, message: 'Saved', type: ToneToastType.success);
    await tester.pump();
    final toast = find.byType(ToneToast);
    expect(_opacityAbove(tester, toast), closeTo(0, 0.01));
    final lift = tester.widget<Transform>(
      find.ancestor(of: toast, matching: find.byType(Transform)).first,
    );
    expect(lift.transform.getTranslation().y, closeTo(24, 0.5));

    await tester.pump(const Duration(milliseconds: 120));
    expect(_opacityAbove(tester, toast), greaterThan(0.2));
    expect(_opacityAbove(tester, toast), lessThan(0.9));

    await tester.pump(const Duration(milliseconds: 240));
    expect(_opacityAbove(tester, toast), closeTo(1, 0.01));
  });

  testWidgets('reduced motion keeps the toast fade and drops the slide', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(body: Center(child: Text('host'))),
      ),
    );
    showToneToast(
      tester.element(find.byType(Scaffold)),
      message: 'Saved',
      type: ToneToastType.success,
    );
    await tester.pump();
    final toast = find.byType(ToneToast);
    final lift = tester.widget<Transform>(
      find.ancestor(of: toast, matching: find.byType(Transform)).first,
    );
    expect(lift.transform.getTranslation().y, closeTo(0, 0.5));
    expect(_opacityAbove(tester, toast), closeTo(0, 0.01));

    await tester.pump(const Duration(milliseconds: 240));
    expect(_opacityAbove(tester, toast), closeTo(1, 0.01));
  });

  testWidgets('a toast fades out over 160 ms when it expires', (tester) async {
    final context = await _pumpHost(tester);
    showToneToast(context, message: 'Saved', type: ToneToastType.success);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    final toast = find.byType(ToneToast);
    expect(_opacityAbove(tester, toast), closeTo(1, 0.01));

    // Success stays for 4 s; the first frame after expiry starts the fade.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(_opacityAbove(tester, toast), closeTo(0.5, 0.1));

    await tester.pump(const Duration(milliseconds: 240));
    expect(toast, findsNothing);
  });

  testWidgets('a phone sheet slides up over 240 ms', (tester) async {
    final context = await _pumpHost(tester);
    unawaited(
      showToneSheet<void>(
        context,
        title: 'Sheet',
        builder: (_) => const Text('sheet body'),
      ),
    );
    await tester.pump();
    final startTop = tester.getTopLeft(find.byKey(toneSheetKey)).dy;
    await tester.pump(const Duration(milliseconds: 120));
    final midTop = tester.getTopLeft(find.byKey(toneSheetKey)).dy;
    await tester.pumpAndSettle();
    final endTop = tester.getTopLeft(find.byKey(toneSheetKey)).dy;

    expect(startTop, greaterThan(midTop));
    expect(midTop, greaterThan(endTop));
  });

  testWidgets('reduced motion sheets fade in without sliding', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(body: Center(child: Text('host'))),
      ),
    );
    unawaited(
      showToneSheet<void>(
        tester.element(find.byType(Scaffold)),
        title: 'Sheet',
        builder: (_) => const Text('sheet body'),
      ),
    );
    await tester.pump();
    final startTop = tester.getTopLeft(find.byKey(toneSheetKey)).dy;
    await tester.pumpAndSettle();
    final endTop = tester.getTopLeft(find.byKey(toneSheetKey)).dy;

    expect(startTop, closeTo(endTop, 0.5));
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.text('sheet body'),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, closeTo(1, 0.01));
  });

  testWidgets('a phone sheet dismisses faster than it opens', (tester) async {
    final context = await _pumpHost(tester);
    unawaited(
      showToneSheet<void>(
        context,
        title: 'Sheet',
        builder: (_) => const Text('sheet body'),
      ),
    );
    await tester.pumpAndSettle();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.maybePop();
    var elapsed = 0;
    while (find.byKey(toneSheetKey).evaluate().isNotEmpty && elapsed < 1000) {
      await tester.pump(const Duration(milliseconds: 10));
      elapsed += 10;
    }
    expect(find.byKey(toneSheetKey), findsNothing);
    // The sheet leaves in 160 ms; it enters in 240 ms.
    expect(elapsed, inInclusiveRange(150, 200));
  });

  testWidgets('a desktop panel slides in from the trailing edge over 240 ms', (
    tester,
  ) async {
    final context = await _pumpHost(tester, size: const Size(1200, 800));
    unawaited(
      showToneSheet<void>(
        context,
        title: 'Panel',
        builder: (_) => const Text('panel body'),
      ),
    );
    await tester.pump();
    final startLeft = tester.getTopLeft(find.byKey(toneSidePanelKey)).dx;
    await tester.pump(const Duration(milliseconds: 120));
    final midLeft = tester.getTopLeft(find.byKey(toneSidePanelKey)).dx;
    await tester.pumpAndSettle();
    final endLeft = tester.getTopLeft(find.byKey(toneSidePanelKey)).dx;

    expect(startLeft, greaterThan(midLeft));
    expect(midLeft, greaterThan(endLeft));
    expect(endLeft, closeTo(1200 - toneSidePanelWidth, 0.5));
  });

  testWidgets('rows of a group arrive together with one 160 ms fade', (
    tester,
  ) async {
    await _pumpHost(
      tester,
      home: const Scaffold(
        body: ToneGroupCard(children: [Text('row one'), Text('row two')]),
      ),
    );
    final first = find.text('row one');
    final second = find.text('row two');
    expect(_opacityAbove(tester, first), closeTo(0, 0.01));
    expect(_opacityAbove(tester, second), closeTo(0, 0.01));

    await tester.pump(const Duration(milliseconds: 80));
    expect(
      _opacityAbove(tester, first),
      closeTo(_opacityAbove(tester, second), 0.001),
    );
    expect(_opacityAbove(tester, first), greaterThan(0.2));

    await tester.pump(AppMotion.standard);
    expect(_opacityAbove(tester, first), closeTo(1, 0.01));
    expect(_opacityAbove(tester, second), closeTo(1, 0.01));
  });

  testWidgets('reduced motion shows group rows at once without a fade', (
    tester,
  ) async {
    await _pumpHost(
      tester,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: const Scaffold(
            body: ToneGroupCard(children: [Text('row one'), Text('row two')]),
          ),
        ),
      ),
    );

    expect(_opacityAbove(tester, find.text('row one')), 1);
    expect(_opacityAbove(tester, find.text('row two')), 1);
  });
}
