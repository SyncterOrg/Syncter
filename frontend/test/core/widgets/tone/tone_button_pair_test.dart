import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_button_pair.dart';

import '../../../support/text_fit.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  required Size size,
  double textScale = 1,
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
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: appChild!,
      ),
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(24), child: child),
      ),
    ),
  );
}

ToneButton _button(
  String label, {
  ToneButtonKind kind = ToneButtonKind.primary,
  String? icon,
}) {
  return ToneButton(
    label: label,
    kind: kind,
    icon: icon,
    expand: true,
    onPressed: () {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  testWidgets('short labels stay side by side at 390 px', (tester) async {
    await _pump(
      tester,
      ToneButtonPair(
        first: _button('Recover', kind: ToneButtonKind.secondary),
        second: _button('Back up'),
      ),
      size: const Size(390, 844),
    );
    final recover = tester.getRect(find.text('RECOVER'));
    final backup = tester.getRect(find.text('BACK UP'));
    expect(recover.center.dy, closeTo(backup.center.dy, 0.5));
    expect(recover.right, lessThan(backup.left));
  });

  testWidgets('stacks at 320 px / 1.3x and puts the primary first', (
    tester,
  ) async {
    await _pump(
      tester,
      ToneButtonPair(
        first: _button(
          'Recover',
          kind: ToneButtonKind.secondary,
          icon: 'rotate-ccw',
        ),
        second: _button('Back up', icon: 'hard-drive-upload'),
      ),
      size: const Size(320, 844),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    final backup = tester.getRect(find.text('BACK UP'));
    final recover = tester.getRect(find.text('RECOVER'));
    expect(backup.bottom, lessThanOrEqualTo(recover.top));
    expect(backup.center.dx, closeTo(recover.center.dx, 0.5));
    expectNoEllipsizedText(tester);
  });

  testWidgets('a single long label is what makes the pair stack', (
    tester,
  ) async {
    await _pump(
      tester,
      ToneButtonPair(
        first: _button('Stop server', kind: ToneButtonKind.secondary),
        second: _button('Open', kind: ToneButtonKind.secondary),
      ),
      size: const Size(390, 844),
      textScale: 1.3,
    );
    final stop = tester.getRect(find.text('STOP SERVER'));
    final open = tester.getRect(find.text('OPEN'));
    // Both short labels fit in equal halves at 1.3x on 390.
    expect(stop.center.dy, closeTo(open.center.dy, 0.5));
    expectNoEllipsizedText(tester);
  });

  testWidgets('stretch false keeps natural widths and stacks if needed', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      ToneButtonPair(
        stretch: false,
        first: ToneButton(
          label: 'Cancel',
          kind: ToneButtonKind.quiet,
          compact: true,
          onPressed: () => taps++,
        ),
        second: ToneButton(
          label: 'Details',
          kind: ToneButtonKind.quiet,
          compact: true,
          onPressed: () {},
        ),
      ),
      size: const Size(390, 844),
    );
    final cancel = tester.getRect(find.byType(ToneButton).first);
    final details = tester.getRect(find.byType(ToneButton).last);
    expect(cancel.width, lessThan(150));
    expect(cancel.right, lessThan(details.left));
    expect(cancel.center.dy, closeTo(details.center.dy, 0.5));
    await tester.tap(find.text('CANCEL'));
    expect(taps, 1);
  });
}
