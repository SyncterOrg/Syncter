import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/activity/application/inline_jobs.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/presentation/backup_queue_panel.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/Users/me/Backups',
);

class _Queue extends BackupQueueController {
  final resumed = <String>[];
  final cancelled = <String>[];

  @override
  BackupQueueState build() => BackupQueueState(
    jobs: [
      BackupQueueJob(
        id: 'job-1',
        repository: _repository,
        request: const BackupRequest(
          sources: ['/Users/me/Docs'],
          backupId: 'pw',
        ),
        status: BackupQueueJobStatus.cancelled,
        paused: true,
        progress: const BackupProgress(
          percentDone: 0.42,
          totalFiles: 100,
          filesDone: 42,
          totalBytes: 1000,
          bytesDone: 420,
        ),
        createdAt: DateTime(2026, 12, 15, 9, 41),
      ),
    ],
  );

  @override
  void resume(String jobId) => resumed.add(jobId);

  @override
  void cancel(String jobId) => cancelled.add(jobId);
}

void main() {
  testWidgets(
    'backup queue panel draws the paused row with Resume and Cancel',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.reset);
      final queue = _Queue();
      final container = ProviderContainer(
        overrides: [backupQueueControllerProvider.overrideWith(() => queue)],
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
      await tester.pump();

      expect(find.text('Paused · /Users/me/Backups'), findsOneWidget);
      expect(find.byTooltip('Resume backup'), findsOneWidget);
      expect(find.byTooltip('Cancel'), findsOneWidget);
      expect(
        container.read(inlineActivityJobIdsProvider),
        contains('backup-job-1'),
      );

      await tester.tap(find.byTooltip('Resume backup'));
      await tester.pump();
      expect(queue.resumed, ['job-1']);

      await tester.tap(find.byTooltip('Cancel'));
      await tester.pump();
      expect(queue.cancelled, ['job-1']);
    },
  );
}
