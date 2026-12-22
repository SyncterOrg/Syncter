import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
import 'package:syncter/src/core/widgets/cancellable_progress.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/presentation/activity_widgets.dart';

/// The job pill and job list over a page, without pulling the whole shell in.
class _ActivityHost extends ConsumerStatefulWidget {
  const _ActivityHost({required this.child});

  final Widget child;

  @override
  ConsumerState<_ActivityHost> createState() => _ActivityHostState();
}

class _ActivityHostState extends ConsumerState<_ActivityHost> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final jobs = ref.watch(activityJobsProvider);
    if (jobs.isEmpty) _open = false;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: widget.child),
          if (jobs.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: _open
                  ? ActivityListPanel(
                      key: activityListKey,
                      jobs: jobs,
                      onOpenActivity: () {},
                    )
                  : ActivityPill(
                      key: activityPillKey,
                      jobs: jobs,
                      onTap: () => setState(() => _open = true),
                    ),
            ),
        ],
      ),
    );
  }
}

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

  testWidgets(
    'progress is an activity job, not a modal; Cancel still stops the task',
    (tester) async {
      final task = Completer<int>();
      var cancels = 0;
      var otherTaps = 0;
      Object? result;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.dark,
            ),
            home: _ActivityHost(
              child: Builder(
                builder: (context) => Column(
                  children: [
                    TextButton(
                      onPressed: () {
                        showCancellableProgress(
                          context,
                          title: 'Repairing versions',
                          task: task.future,
                          onCancel: () async {
                            cancels++;
                            task.completeError(
                              const FfiException(
                                'repair cancelled',
                                code: 'CANCELLED',
                              ),
                            );
                          },
                        ).then<void>(
                          (value) => result = value,
                          onError: (Object e) => result = e,
                        );
                      },
                      child: const Text('Open'),
                    ),
                    TextButton(
                      onPressed: () => otherTaps++,
                      child: const Text('Other'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();

      // job pill shows the job; no blocking dialog is open.
      expect(find.byKey(activityPillKey), findsOneWidget);
      expect(find.text('Repairing versions'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);

      // The user keeps using the app while the job runs.
      await tester.tap(find.text('Other'));
      await tester.pump();
      expect(otherTaps, 1);

      // Tapping the pill opens job list with the job's Cancel button.
      await tester.tap(find.byKey(activityPillKey));
      await tester.pumpAndSettle();
      expect(find.byKey(activityListKey), findsOneWidget);
      expect(find.text('Open Activity'), findsOneWidget);

      await tester.tap(find.byTooltip('Cancel Repairing versions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(cancels, 1);
      expect(result, isA<FfiException>());
      expect((result! as FfiException).isCancelled, isTrue);
      expect(find.byKey(activityPillKey), findsNothing);
      expect(find.byKey(activityListKey), findsNothing);
    },
  );

  testWidgets('the user can navigate to another route while it runs', (
    tester,
  ) async {
    final task = Completer<int>();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: _ActivityHost(
            child: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () {
                      unawaited(
                        showCancellableProgress(
                          context,
                          title: 'Copying versions',
                          task: task.future,
                          onCancel: () async {},
                        ),
                      );
                    },
                    child: const Text('Start'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(body: Text('Other')),
                      ),
                    ),
                    child: const Text('Open page'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(find.byKey(activityPillKey), findsOneWidget);

    await tester.tap(find.text('Open page'));
    await tester.pumpAndSettle();
    expect(find.text('Other'), findsOneWidget);

    Navigator.of(tester.element(find.text('Other'))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsOneWidget);

    task.complete(1);
    await tester.pump();
  });

  testWidgets('task result closes the activity job', (tester) async {
    final task = Completer<int>();
    Object? result;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showCancellableProgress(
                    context,
                    title: 'Copying versions',
                    task: task.future,
                    onCancel: () async {},
                  ).then<void>((value) => result = value);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    task.complete(7);
    await tester.pump();
    expect(result, 7);
  });
}
