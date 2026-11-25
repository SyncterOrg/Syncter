import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/quiet_ui.dart';

void main() {
  testWidgets('back row is a labelled 48 px button with a tooltip', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var backs = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuietHeader(
            title: 'Settings',
            onBack: () => backs++,
          ),
        ),
      ),
    );

    final backRow = find.byType(QuietBackRow);
    expect(tester.getSize(backRow), const Size(48, 48));
    expect(find.byTooltip('Back'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Back')),
      isSemantics(label: 'Back', isButton: true, hasTapAction: true),
    );

    await tester.tap(backRow);
    expect(backs, 1);
    semantics.dispose();
  });

  testWidgets('page title and section labels are headings', (tester) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              QuietHeader(title: 'Settings'),
              QuietSectionLabel('Account'),
            ],
          ),
        ),
      ),
    );

    expect(
      tester.getSemantics(find.text('Settings')),
      isSemantics(label: 'Settings', isHeader: true),
    );
    expect(
      tester.getSemantics(find.text('Account')),
      isSemantics(label: 'Account', isHeader: true),
    );
    semantics.dispose();
  });
}
