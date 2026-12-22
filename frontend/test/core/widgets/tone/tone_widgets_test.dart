import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/halftone_painter.dart';
import 'package:syncter/src/core/widgets/tone/tone_banner.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_glow_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon.dart';
import 'package:syncter/src/core/widgets/tone/tone_illustration.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';

Future<void> _pump(
  WidgetTester tester,
  Brightness brightness,
  Widget child, {
  Size size = const Size(390, 1400),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: brightness,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: child,
        ),
      ),
    ),
  );
}

Widget _sampleWidgets() {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ToneButton(
        label: 'Back up now',
        icon: 'hard-drive-upload',
        onPressed: () {},
      ),
      const SizedBox(height: 16),
      const ToneButton(
        label: 'Restore',
        kind: ToneButtonKind.secondary,
        onPressed: _noop,
      ),
      const SizedBox(height: 16),
      const ToneButton(
        label: 'Delete',
        kind: ToneButtonKind.danger,
        icon: 'trash',
        onPressed: _noop,
      ),
      const SizedBox(height: 16),
      const ToneButton(
        label: 'Not now',
        kind: ToneButtonKind.quiet,
        onPressed: _noop,
      ),
      const SizedBox(height: 16),
      const ToneButton(label: 'Saving', onPressed: null, loading: true),
      const SizedBox(height: 16),
      const ToneButton(label: 'Disabled', onPressed: null),
      const SizedBox(height: 24),
      const Row(
        children: [
          ToneIcon(
            'shield-check',
            role: ToneRole.cloud,
            semanticLabel: 'Protected',
          ),
          SizedBox(width: 12),
          ToneTile(icon: 'laptop', role: ToneRole.device),
          SizedBox(width: 12),
          ToneTile(provider: 'google-drive'),
          SizedBox(width: 12),
          ToneBadge('2'),
        ],
      ),
      const SizedBox(height: 24),
      const ToneProgressBar(value: 0.42, role: ToneRole.teal),
      const SizedBox(height: 12),
      const ToneProgressBar(value: 0.74, role: ToneRole.cloud, height: 6),
      const SizedBox(height: 24),
      const ToneGlowCard(
        role: ToneRole.cloud,
        child: Text('Your files are protected'),
      ),
      const SizedBox(height: 24),
      ToneBanner(
        role: ToneRole.amber,
        title: "Home NAS can't be reached",
        body: "Retries when it's back online.",
        actionLabel: 'Retry',
        onAction: () {},
      ),
      const SizedBox(height: 24),
      ToneEmptyState(
        subject: ToneIllustrationSubject.files,
        title: 'This folder is empty',
        body: 'Files you back up or sync into this folder show up here.',
        actionLabel: 'Add files',
        actionIcon: 'plus',
        onAction: () {},
        secondaryLabel: 'Learn more',
        onSecondary: () {},
      ),
      const SizedBox(height: 24),
      const SizedBox(
        width: 358,
        child: ToneToast(
          message: 'Backup deleted',
          sub: 'Old laptop · 12 versions',
          type: ToneToastType.error,
          actionLabel: 'Undo',
        ),
      ),
      const SizedBox(height: 12),
      const SizedBox(
        width: 358,
        child: ToneToast(
          message: 'Backup complete',
          type: ToneToastType.success,
        ),
      ),
      const SizedBox(height: 12),
      const SizedBox(
        width: 358,
        child: ToneToast(message: 'Sync running', type: ToneToastType.info),
      ),
      const SizedBox(height: 12),
      const SizedBox(
        width: 358,
        child: ToneToast(
          message: 'Disk almost full',
          type: ToneToastType.warning,
        ),
      ),
    ],
  );
}

void _noop() {}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('tone widgets render in $brightness', (tester) async {
      await _pump(tester, brightness, _sampleWidgets());
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.takeException(), isNull);
      expect(find.text('BACK UP NOW'), findsOneWidget);
      expect(find.text('Your files are protected'), findsOneWidget);
      expect(find.byType(ToneGlowCard), findsOneWidget);
      expect(find.byType(ToneBanner), findsOneWidget);
      expect(find.byType(ToneEmptyState), findsOneWidget);
      expect(find.byType(ToneBadge), findsOneWidget);
      expect(find.byType(ToneIllustration), findsOneWidget);
      expect(find.byType(ToneToast), findsNWidgets(4));
    });

    testWidgets('illustration picks the $brightness asset', (tester) async {
      await _pump(
        tester,
        brightness,
        const ToneIllustration(ToneIllustrationSubject.protected, size: 140),
      );
      final picture = tester.widget<SvgPicture>(find.byType(SvgPicture));
      final loader = picture.bytesLoader as SvgAssetLoader;
      final suffix = brightness == Brightness.dark ? 'dark' : 'light';
      expect(loader.assetName, 'assets/illustrations/protected-$suffix.svg');
      expect(find.byType(ExcludeSemantics), findsWidgets);
    });
  }

  testWidgets('ToneIllustration exposes semantics only when asked', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      Brightness.dark,
      const Column(
        children: [
          ToneIllustration(ToneIllustrationSubject.done, size: 80),
          ToneIllustration(
            ToneIllustrationSubject.done,
            size: 80,
            excludeFromSemantics: false,
            alignment: Alignment.centerLeft,
          ),
        ],
      ),
    );
    expect(find.byType(ExcludeSemantics), findsWidgets);
    semantics.dispose();
  });

  test('all 18 illustration subjects are declared', () {
    // The amber empty-side card carries the "skipped" art, so
    // its subject joined the 17 the Screen tone shipped with.
    expect(ToneIllustrationSubject.values, hasLength(18));
    expect(ToneIllustrationSubject.values, contains(ToneIllustrationSubject.skipped));
  });

  testWidgets('ToneButton fires, blocks disabled and shows loading', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      Brightness.dark,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ToneButton(label: 'Go', onPressed: () => taps++),
          const SizedBox(height: 16),
          const ToneButton(label: 'Off', onPressed: null),
          const SizedBox(height: 16),
          const ToneButton(label: 'Busy', onPressed: null, loading: true),
          const SizedBox(height: 12),
          const ToneButton(
            label: 'Saving changes',
            onPressed: null,
            loading: true,
            expand: true,
          ),
        ],
      ),
    );
    expect(tester.getSize(find.byType(ToneButton).first).height, 50);
    expect(find.text('SAVING CHANGES'), findsOneWidget);
    await tester.tap(find.text('GO'));
    expect(taps, 1);
    await tester.tap(find.text('OFF'), warnIfMissed: false);
    expect(taps, 1);
    expect(find.text('BUSY'), findsOneWidget);
    expect(find.byType(ToneLoader), findsNWidgets(2));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final busyButton = tester.getRect(find.byType(ToneButton).last);
    expect(find.text('SAVING CHANGES'), findsOneWidget);
    final loader = tester.getRect(find.byType(ToneLoader).last);
    expect(loader.right, closeTo(busyButton.right - 16, 0.5));
  });

  testWidgets('ToneButton compact is 40 px and semantics label is exposed', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      Brightness.light,
      ToneButton(
        label: 'Retry',
        compact: true,
        semanticsLabel: 'Retry backup',
        onPressed: _noop,
      ),
    );
    expect(tester.getSize(find.byType(ToneButton)).height, 40);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Retry backup')),
      isSemantics(
        label: 'Retry backup',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('ToneTile and ToneBadge announce labels and provider marks', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      Brightness.dark,
      const Row(
        children: [
          ToneTile(icon: 'cloud', role: ToneRole.cloud, semanticLabel: 'Cloud'),
          ToneTile(provider: 'dropbox'),
          ToneBadge('3'),
        ],
      ),
    );
    expect(find.bySemanticsLabel('Cloud'), findsOneWidget);
    expect(find.bySemanticsLabel('3'), findsOneWidget);
    expect(tester.getSize(find.byType(ToneTile).first), const Size(40, 40));
    semantics.dispose();
  });

  testWidgets('ToneProgressBar animates determinate and sweeps indeterminate', (
    tester,
  ) async {
    await _pump(
      tester,
      Brightness.dark,
      const Column(
        children: [
          ToneProgressBar(value: 0.42, role: ToneRole.teal),
          SizedBox(height: 12),
          ToneProgressBar(indeterminate: true, role: ToneRole.violet),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.byType(ToneProgressBar), findsNWidgets(2));
    // Tear down the repeating indeterminate animation cleanly.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ToneBanner and ToneEmptyState actions fire', (tester) async {
    var retries = 0;
    var adds = 0;
    var secondary = 0;
    await _pump(
      tester,
      Brightness.dark,
      Column(
        children: [
          ToneBanner(
            role: ToneRole.amber,
            title: 'Offline',
            body: 'Retries later.',
            actionLabel: 'Retry',
            onAction: () => retries++,
          ),
          const SizedBox(height: 16),
          ToneEmptyState(
            subject: ToneIllustrationSubject.files,
            title: 'Empty',
            body: 'Nothing here.',
            actionLabel: 'Add files',
            onAction: () => adds++,
            secondaryLabel: 'Learn more',
            onSecondary: () => secondary++,
          ),
        ],
      ),
    );
    await tester.tap(find.text('RETRY'));
    await tester.tap(find.text('ADD FILES'));
    await tester.tap(find.text('Learn more'));
    expect([retries, adds, secondary], [1, 1, 1]);
  });

  test('HalftonePainter compares all fields and paints every kind', () {
    const base = HalftonePainter(
      kind: HalftoneKind.radialGlow,
      color: Color(0xFF3468E8),
      radius: 100,
      center: Alignment(0.5, 0),
    );
    expect(base.shouldRepaint(base), isFalse);
    expect(
      base.shouldRepaint(
        const HalftonePainter(
          kind: HalftoneKind.radialGlow,
          color: Color(0xFF3468E8),
          radius: 100,
          center: Alignment(0.5, 0),
        ),
      ),
      isFalse,
    );
    expect(
      base.shouldRepaint(
        const HalftonePainter(
          kind: HalftoneKind.radialGlow,
          color: Color(0xFF059669),
          radius: 100,
          center: Alignment(0.5, 0),
        ),
      ),
      isTrue,
    );
    expect(
      base.shouldRepaint(
        const HalftonePainter(
          kind: HalftoneKind.tabFloor,
          color: Color(0xFF3468E8),
        ),
      ),
      isTrue,
    );

    for (final kind in HalftoneKind.values) {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      HalftonePainter(
        kind: kind,
        color: const Color(0xFFFFFFFF),
        radius: 40,
      ).paint(canvas, const Size(110, 60));
      recorder.endRecording().dispose();
    }
  });
  testWidgets('ToneButton sizes to its label unless expand is set', (
    tester,
  ) async {
    await _pump(
      tester,
      Brightness.dark,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ToneButton(label: 'Go', onPressed: _noop),
          SizedBox(
            width: 342,
            child: ToneButton(label: 'Go', expand: true, onPressed: _noop),
          ),
        ],
      ),
    );
    final buttons = find.byType(ToneButton);
    expect(tester.getSize(buttons.at(0)).width, lessThan(342));
    expect(tester.getSize(buttons.at(1)).width, 342);
  });

  testWidgets(
    'ToneProgressPainter P1 paints one accent colour, not a gradient',
    (tester) async {
      final bytes = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        const painter = ToneProgressPainter(
          start: 0,
          end: 0.5,
          colors: [Color(0xFFFF0000), Color(0xFF0000FF)],
          dotColor: Color(0xFF00FF00),
          trackColor: Color(0xFF202020),
          barHeight: 4,
        );
        painter.paint(canvas, const Size(100, 4));
        final image = await recorder.endRecording().toImage(100, 4);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!.buffer.asUint8List();
      }))!;
      final offset = (1 * 100 + 2) * 4;
      expect(bytes[offset], closeTo(0, 2));
      expect(bytes[offset + 1], closeTo(255, 2));
      expect(bytes[offset + 2], closeTo(0, 2));
    },
  );

  testWidgets('ToneBanner heights follow the design for 1, 2 and 3 lines', (
    tester,
  ) async {
    await _pump(
      tester,
      Brightness.dark,
      Column(
        children: [
          const SizedBox(
            width: 342,
            child: ToneBanner(role: ToneRole.device, title: 'Paused'),
          ),
          const SizedBox(height: 12),
          const SizedBox(
            width: 342,
            child: ToneBanner(
              role: ToneRole.amber,
              title: 'Offline',
              body: 'Retries later.',
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: 342,
            child: ToneBanner(
              role: ToneRole.amber,
              title: 'Offline',
              body: 'Retries later.',
              actionLabel: 'Retry',
              onAction: _noop,
            ),
          ),
        ],
      ),
    );
    final banners = find.byType(ToneBanner);
    expect(tester.getSize(banners.at(0)).height, 52);
    expect(tester.getSize(banners.at(1)).height, 72);
    expect(tester.getSize(banners.at(2)).height, 84);
  });

  testWidgets('tone components do not overflow at 320 px and 1.3x text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ToneBanner(
                  role: ToneRole.amber,
                  title: "Home NAS can't be reached",
                  body: "Retries when it's back online.",
                  actionLabel: 'Retry',
                  onAction: _noop,
                ),
                const SizedBox(height: 12),
                ToneButton(
                  label: 'Recover into a new subfolder',
                  expand: true,
                  onPressed: _noop,
                ),
                const SizedBox(height: 12),
                const SizedBox(
                  width: 272,
                  child: ToneToast(
                    message: 'Backup deleted',
                    sub: 'Old laptop · 12 versions',
                    role: ToneRole.rose,
                    icon: 'trash',
                    actionLabel: 'Undo',
                    countdown: 0.6,
                  ),
                ),
                const SizedBox(height: 12),
                ToneEmptyState(
                  subject: ToneIllustrationSubject.files,
                  title: 'This folder is empty',
                  body: 'Files you back up or sync into this folder show up here.',
                  actionLabel: 'Add files',
                  actionIcon: 'plus',
                  onAction: _noop,
                  secondaryLabel: 'Learn more',
                  onSecondary: _noop,
                ),
                const ToneProgressBar(value: 0.42, role: ToneRole.teal),
                const ToneProgressBar(
                  indeterminate: true,
                  role: ToneRole.violet,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
