import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/snapshot_browser_screen.dart';

void main() {
  testWidgets(
    'extracting dialog closes inside a nested navigator and keeps the page',
    (tester) async {
      late VoidCallback dismiss;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            // The Backup tab hosts pages in a nested navigator like this one.
            home: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Backup home')),
              ),
            ),
          ),
        ),
      );

      final nested = tester.state<NavigatorState>(find.byType(Navigator).last);
      nested.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    dismiss = showExtractingDialog(context, 'photo.jpg'),
                child: const Text('Browser page'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Browser page'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Downloading'), findsOneWidget);

      dismiss();
      dismiss(); // A second call must not pop the page underneath.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Downloading'), findsNothing);
      expect(find.text('Browser page'), findsOneWidget);
    },
  );

  testWidgets('extracting dialog Cancel stops the download', (tester) async {
    var cancels = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showExtractingDialog(
                  context,
                  'photo.jpg',
                  onCancel: () async => cancels++,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(cancels, 1);
  });
}
