import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_illustration.dart';
import 'package:syncter/src/features/account/presentation/gate_ui.dart';

Future<void> _pumpGate(
  WidgetTester tester, {
  required double height,
  double width = 1440,
  double topInset = 45,
  double formHeight = 240,
  ToneIllustrationSubject? art,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: Brightness.dark,
      ),
      home: Column(
        children: [
          if (topInset > 0) SizedBox(height: topInset),
          Expanded(
            child: ToneGateScaffold(
              title: 'Create your Syncter password',
              subtitle: 'One password unlocks all your backups on this device.',
              wordmark: true,
              art: art,
              child: SizedBox(
                key: const ValueKey('gate.form'),
                height: formHeight,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

double _bandCenter(double height) => height >= 860 ? 500 : (140 + height) / 2;

void main() {
  testWidgets('desktop gate puts the wordmark at y 140 and centres in band', (
    tester,
  ) async {
    await _pumpGate(tester, height: 900, topInset: 0);

    final wordmark = tester.getRect(find.byType(ToneGateWordmark));
    expect(wordmark.top, 140);
    expect(wordmark.left, 130);

    final title = tester.getRect(find.text('Create your Syncter password'));
    final form = tester.getRect(find.byKey(const ValueKey('gate.form')));
    expect(title.left, 770);
    expect(form.left, 770);
    expect(form.width, 560);
    // The 240 px form sits below the title; the block (title + subtitle +
    // form) is centred in the 140–860 band, so its midpoint is 500.
    final blockTop = title.top;
    final blockBottom = form.bottom;
    expect((blockTop + blockBottom) / 2, closeTo(500, 1.5));
  });

  testWidgets('desktop gate accounts for the 45 px window title bar', (
    tester,
  ) async {
    await _pumpGate(tester, height: 900);

    final wordmark = tester.getRect(find.byType(ToneGateWordmark));
    // Local y 95 + the 45 px title bar = window y 140 (desktop design).
    expect(wordmark.top, 140);
    expect(wordmark.left, 130);
    final title = tester.getRect(find.text('Create your Syncter password'));
    final form = tester.getRect(find.byKey(const ValueKey('gate.form')));
    expect((title.top + form.bottom) / 2, closeTo(500, 1.5));
  });

  for (final size in const [
    Size(1100, 800),
    Size(1440, 900),
    Size(1920, 1080),
  ]) {
    testWidgets(
      'desktop gate keeps the wordmark and band at '
      '${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await _pumpGate(
          tester,
          width: size.width,
          height: size.height,
          art: ToneIllustrationSubject.first,
        );

        final wordmark = tester.getRect(find.byType(ToneGateWordmark));
        expect(wordmark.top, 140);
        expect(wordmark.left, greaterThanOrEqualTo(40));
        if (size.width == 1440) expect(wordmark.left, 130);
        final title = tester.getRect(find.text('Create your Syncter password'));
        final form = tester.getRect(find.byKey(const ValueKey('gate.form')));
        expect(
          (title.top + form.bottom) / 2,
          closeTo(_bandCenter(size.height), 1.5),
        );
        expect(title.overlaps(wordmark), isFalse);
        expect(form.overlaps(wordmark), isFalse);
        final art = _artRect(tester);
        if (art != null) expect(art.overlaps(wordmark), isFalse);
      },
    );
  }

  testWidgets('short desktop window scrolls and never overlaps the wordmark', (
    tester,
  ) async {
    await _pumpGate(
      tester,
      width: 1100,
      height: 640,
      formHeight: 900,
      art: ToneIllustrationSubject.first,
    );

    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    final wordmark = tester.getRect(find.byType(ToneGateWordmark));
    expect(wordmark.top, 140);
    final title = tester.getRect(find.text('Create your Syncter password'));
    final form = tester.getRect(find.byKey(const ValueKey('gate.form')));
    expect(title.overlaps(wordmark), isFalse);
    expect(form.overlaps(wordmark), isFalse);
    final art = _artRect(tester);
    expect(art, isNotNull);
    expect(art!.overlaps(wordmark), isFalse);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await tester.pump();
    final scrolledWordmark = tester.getRect(find.byType(ToneGateWordmark));
    expect(scrolledWordmark.top, lessThan(140));
    final scrolledTitle = tester.getRect(
      find.text('Create your Syncter password'),
    );
    final scrolledForm = tester.getRect(find.byKey(const ValueKey('gate.form')));
    expect(scrolledTitle.overlaps(scrolledWordmark), isFalse);
    expect(scrolledForm.overlaps(scrolledWordmark), isFalse);
    expect(_artRect(tester)!.overlaps(scrolledWordmark), isFalse);
  });

  testWidgets('desktop gate back arrow floats above the heading', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: Column(
          children: [
            const SizedBox(height: 45),
            Expanded(
              child: ToneGateScaffold(
                title: 'Set up from your account',
                subtitle: 'Sign in on this device, then unlock your backups.',
                onBack: () {},
                art: ToneIllustrationSubject.signin,
                child: const SizedBox(
                  key: ValueKey('gate.form'),
                  height: 240,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    final title = tester.getRect(find.text('Set up from your account'));
    final form = tester.getRect(find.byKey(const ValueKey('gate.form')));
    // The back button is not part of the centred block: the block centre
    // stays at the design band midpoint (500).
    expect((title.top + form.bottom) / 2, closeTo(500, 1.5));
    final back = tester.getRect(find.byType(ToneGateBackButton));
    expect(back.top, closeTo(title.top - 47, 0.5));
    expect(back.right, closeTo(770 + 560, 0.5));
  });
}

Rect? _artRect(WidgetTester tester) {
  final finder = find.byType(ToneIllustration);
  if (finder.evaluate().isEmpty) return null;
  return tester.getRect(finder);
}
