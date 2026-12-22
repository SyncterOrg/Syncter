import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/app.dart';

void main() {
  testWidgets('sync failed toast offers Retry', (tester) async {
    var retried = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showSyncFailedToast(context, onRetry: () => retried++),
              child: const Text('show'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show'));
    await tester.pump();

    expect(
      find.text('Sync failed. Check your connection and try again.'),
      findsOneWidget,
    );
    expect(find.text('RETRY'), findsOneWidget);

    await tester.tap(find.text('RETRY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    expect(retried, 1);
    expect(
      find.text('Sync failed. Check your connection and try again.'),
      findsNothing,
    );
  });
}
