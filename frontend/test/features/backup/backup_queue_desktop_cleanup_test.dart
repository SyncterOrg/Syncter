import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/ffi/scheduler_ffi.dart';
import 'package:syncter/src/core/ffi/scheduler_state_controller.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/presentation/backup_queue_panel.dart';

/// Answers the scheduler exports from a list the test controls. Cancelling a
/// waiting cleanup removes it, as the Go service does.
class _FakeSchedulerFfi implements SchedulerFfi {
  _FakeSchedulerFfi(this.waiting);

  final List<Map<String, String>> waiting;
  final List<String> cancelled = [];

  @override
  String invoke(String export, String? inputJson) {
    switch (export) {
      case 'SyncterSchedulerState':
        return _envelope({
          'running': true,
          'mode': 'desktop',
          'lease': 'held',
          'waitingCleanups': waiting,
        });
      case 'SyncterSchedulerCancelWaitingCleanup':
        final input = jsonDecode(inputJson!) as Map<String, dynamic>;
        final id = input['repositoryId'] as String;
        cancelled.add(id);
        waiting.removeWhere((entry) => entry['repositoryId'] == id);
        return _envelope({'cancelled': true, 'repositoryId': id});
    }
    throw StateError('unexpected export $export');
  }

  static String _envelope(Map<String, Object?> data) =>
      jsonEncode({'success': true, 'exit_code': 0, 'data': data});
}

/// The desktop state comes from the scheduler transport, not from a timer.
class _DesktopSchedulerState extends SchedulerStateController {
  @override
  SchedulerState build() => ref.read(schedulerTransportProvider).state();

  @override
  Future<void> refresh() async {
    state = ref.read(schedulerTransportProvider).state();
  }
}

class _EmptyQueue extends BackupQueueController {
  @override
  BackupQueueState build() => const BackupQueueState();
}

void main() {
  testWidgets('desktop shows the waiting cleanup from scheduler state and '
      'its × clears it without a toast', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 800);
    addTearDown(tester.view.reset);

    final ffi = _FakeSchedulerFfi([
      {'repositoryId': 'repo-desktop', 'name': 'MacBook Pro'},
    ]);
    final container = ProviderContainer(
      overrides: [
        waitingCleanupsFromSchedulerProvider.overrideWithValue(true),
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(ffi),
        ),
        schedulerStateControllerProvider.overrideWith(
          () => _DesktopSchedulerState(),
        ),
        backupQueueControllerProvider.overrideWith(() => _EmptyQueue()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: BackupQueuePanel()),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Cleanup · MacBook Pro'), findsOneWidget);
    expect(find.text('Queued · starts after the backup'), findsOneWidget);

    await tester.tap(find.byTooltip('Cancel'));
    await tester.pump();

    expect(ffi.cancelled, ['repo-desktop']);
    expect(find.text('Cleanup · MacBook Pro'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(container.read(waitingCleanupsProvider), isEmpty);
  });
}
