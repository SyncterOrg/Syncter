import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/app.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';

import '../../support/text_fit.dart';

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(loadToneTestFonts);

  testWidgets('startup loading shows the protected art, copy and bar', (
    tester,
  ) async {
    await _pump(tester, const StartupLoadingView());

    expect(find.text('Opening Syncter…'), findsOneWidget);
    expect(find.text('Checking your backups and settings.'), findsOneWidget);
    expect(find.byType(ToneProgressBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup loading fits at 320 px with 1.3x text', (tester) async {
    await _pump(
      tester,
      const StartupLoadingView(),
      size: const Size(320, 640),
      textScale: 1.3,
    );

    expect(find.text('Opening Syncter…'), findsOneWidget);
    expectNoEllipsizedText(tester, context: 'startup loading 320/1.3x');
  });

  testWidgets(
    'startup loading desktop uses the gate layout with a 560 px bar',
    (tester) async {
      await _pump(
        tester,
        const StartupLoadingView(),
        size: const Size(1440, 900),
      );

      expect(find.text('Opening Syncter…'), findsOneWidget);
      final bar = tester.getSize(find.byType(ToneProgressBar));
      expect(bar.width, 560);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('startup error retries and discloses details', (tester) async {
    var retried = 0;
    await _pump(
      tester,
      StartupErrorView(error: StateError('boom'), onRetry: () => retried++),
    );

    expect(find.text("Syncter couldn't open"), findsOneWidget);
    expect(
      find.text(
        'Something went wrong while loading your backups. '
        'Your data has not been changed.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('boom'), findsNothing);

    await tester.tap(find.text('TRY AGAIN'));
    await tester.pump();
    expect(retried, 1);

    await tester.tap(find.text('Details'));
    await tester.pump();
    expect(find.textContaining('boom'), findsOneWidget);
    await tester.tap(find.text('Hide details'));
    await tester.pump();
    expect(find.textContaining('boom'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a database of a newer Syncter asks for an update', (
    tester,
  ) async {
    await _pump(
      tester,
      StartupErrorView(error: const NewerDatabaseException(), onRetry: () {}),
      size: const Size(320, 640),
      textScale: 1.3,
    );

    expect(
      find.text(
        'A newer version of Syncter was used on this device. '
        'Update Syncter to open it. Your data has not been changed.',
      ),
      findsOneWidget,
    );
    expectNoEllipsizedText(tester, context: 'newer database 320/1.3x');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a database with an older schema says that it cannot open', (
    tester,
  ) async {
    await _pump(
      tester,
      StartupErrorView(error: const OlderDatabaseException(), onRetry: () {}),
      size: const Size(320, 640),
      textScale: 1.3,
    );

    expect(
      find.text(
        'This version of Syncter cannot open the data on this device. '
        'Your data has not been changed.',
      ),
      findsOneWidget,
    );
    expectNoEllipsizedText(tester, context: 'older database 320/1.3x');
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup error fits at 320 px with 1.3x text', (tester) async {
    await _pump(
      tester,
      StartupErrorView(error: StateError('boom'), onRetry: () {}),
      size: const Size(320, 640),
      textScale: 1.3,
    );

    expect(find.text("Syncter couldn't open"), findsOneWidget);
    expectNoEllipsizedText(tester, context: 'startup error 320/1.3x');
    expect(find.text('Details'), findsOneWidget);
  });
}
