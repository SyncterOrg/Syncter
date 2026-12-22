import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';

/// Taps must land on a control as soon as the person can see it, while a
/// toast or sheet is still sliding in. Tests tap where the control is painted,
/// which is where a finger would go.
Future<void> _pumpHost(WidgetTester tester, Widget home) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: Brightness.dark,
      ),
      home: home,
    ),
  );
}

void main() {
  testWidgets('an Undo tap lands while the toast is still sliding in', (
    tester,
  ) async {
    var undone = 0;
    await _pumpHost(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showToneToast(
              context,
              message: 'Backup deleted',
              actionLabel: 'Undo',
              onAction: () => undone++,
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    await tester.tap(find.text('UNDO'));
    await tester.pump();

    expect(undone, 1);
  });

  testWidgets('a sheet button taps through while the sheet is sliding in', (
    tester,
  ) async {
    var taps = 0;
    await _pumpHost(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showToneSheet<void>(
              context,
              title: 'Sheet',
              builder: (_) => TextButton(
                onPressed: () => taps++,
                child: const Text('Inside'),
              ),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    // The button is below the screen edge for the first ~75 ms of the slide,
    // so wait until it is on screen before tapping.
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      tester.getCenter(find.text('Inside')).dy,
      lessThan(tester.view.physicalSize.height / tester.view.devicePixelRatio),
    );

    await tester.tap(find.text('Inside'));
    await tester.pump();

    expect(taps, 1);
  });
}
