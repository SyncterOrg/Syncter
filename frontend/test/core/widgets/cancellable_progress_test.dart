import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
import 'package:syncter/src/core/widgets/cancellable_progress.dart';

void main() {
  test('a cancelled engine call reads as cancelled, not as a failure', () {
    const cancelled = FfiException(
      'check cancelled',
      code: 'CANCELLED',
      exitCode: 130,
    );
    expect(isCancelledError(cancelled), isTrue);
    expect(uiErrorMessage(cancelled), 'Cancelled.');
    // Go's own "context canceled" is an interruption, not a user cancel.
    expect(isCancelledError(Exception('context canceled')), isFalse);
  });

  testWidgets('Cancel calls onCancel and the task error closes the dialog', (
    tester,
  ) async {
    final task = Completer<int>();
    var cancels = 0;
    Object? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showCancellableProgress(
                  context,
                  title: 'Repairing versions',
                  task: task.future,
                  onCancel: () async {
                    cancels++;
                    task.completeError(
                      const FfiException('repair cancelled', code: 'CANCELLED'),
                    );
                  },
                ).then<void>(
                  (value) => result = value,
                  onError: (Object e) => result = e,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    // The indeterminate bar animates forever, so pump instead of settling.
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Repairing versions'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(cancels, 1);
    expect(find.text('Repairing versions'), findsNothing);
    expect(result, isA<FfiException>());
    expect((result! as FfiException).isCancelled, isTrue);
  });
}
