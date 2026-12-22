import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/desktop/desktop_app_jobs.dart';
import 'package:syncter/src/core/desktop/desktop_shell.dart';
import 'package:syncter/src/core/desktop/desktop_shell_provider.dart';
import 'package:syncter/src/core/desktop/tray_menu_model.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/app_lock/application/app_lock_controller.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

BackupQueueJob _job({bool paused = false}) => BackupQueueJob(
  id: 'manual-1',
  repository: const RepositoryConfig(id: 'r1', name: 'Photos', path: '/b'),
  request: const BackupRequest(backupId: 'r1', sources: ['/photos']),
  status: BackupQueueJobStatus.archiving,
  progress: const BackupProgress(percentDone: 0.42, totalFiles: 9),
  createdAt: DateTime(2026),
  paused: paused,
);

/// The scheduler's view of a backup started in the app: a slot holder without
/// a name.
const _slotHolder = SchedulerState(
  running: true,
  mode: 'desktop',
  lease: 'held',
  vault: SchedulerVaultState(unlocked: true, reason: ''),
  active: SchedulerActive(
    kind: 'backup',
    jobId: 'manual-1',
    pairId: '',
    repositoryId: '',
    title: '',
    status: 'active',
    progress: 0,
    filesDone: 0,
    filesTotal: 0,
    bytesDone: 0,
    bytesTotal: 0,
    paused: false,
  ),
  queued: [],
  paused: [],
  permissionBlocked: false,
  lastError: '',
);

ActivityJob _activity(
  String id,
  String icon,
  String title, {
  double? fraction,
  bool paused = false,
}) => ActivityJob(
  id: id,
  role: ToneRole.device,
  icon: icon,
  title: title,
  subtitle: '',
  fraction: fraction,
  paused: paused,
);

class _Queue extends BackupQueueController {
  _Queue(this.initial);

  final BackupQueueState initial;
  final List<String> calls = [];

  @override
  BackupQueueState build() => initial;
  @override
  void pause(String jobId) => calls.add('pause:$jobId');
  @override
  void cancel(String jobId) => calls.add('cancel:$jobId');
}

class _Locked extends AppLockController {
  @override
  AppLockState build() => const AppLockState(locked: true, loaded: true);
}

final _hostProvider = Provider(ProviderDesktopHost.new);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a backup started in the app shows its name and progress', () {
    final state = withAppBackups(
      _slotHolder,
      BackupQueueState(jobs: [_job()], activeJobId: 'manual-1'),
    );
    final menu = buildTrayMenu(state, hasBackups: true);

    expect(menu.statusLine, 'Backing up Photos · 42%');
    expect(
      menu.entries.firstWhere((e) => e.label == 'Pause').targetId,
      'manual-1',
    );
    expect(
      runningWorkFromScheduler(state)!.body,
      'Photos is at 42%. If you quit, it stops now and goes on when you start '
      'Syncter again.',
    );
  });

  test('a backup paused in the app can be resumed from the tray', () {
    final state = withAppBackups(
      SchedulerState.initial,
      BackupQueueState(jobs: [_job(paused: true)]),
    );
    final menu = buildTrayMenu(state, hasBackups: true);

    expect(menu.kind, TrayStateKind.paused);
    expect(menu.detailLine, 'Photos');
    expect(menu.entries.map((e) => e.label), contains('Resume backups'));
  });

  test('the quit question names the job', () {
    RunningWork? work(ActivityJob job) => runningWorkFromJobs([job]);

    final recovery = work(
      _activity('restore', 'rotate-ccw', 'Restoring Photos', fraction: 0.42),
    )!;
    expect(recovery.headline, 'A recovery is running');
    expect(
      recovery.body,
      "Photos is at 42%. If you quit, it stops now. You'll need to start the "
      'recovery again.',
    );
    expect(
      work(_activity('extract', 'download', 'Downloading 3 files'))!.headline,
      'A download is running',
    );
    expect(
      work(_activity('folder-sync-1', 'arrow-left-right', 'Work'))!.headline,
      'A folder sync is running',
    );
    expect(
      work(_activity('transfer-1', 'arrow-left-right', 'Moving 3 files'))!
          .headline,
      'A job is running',
    );
    expect(work(_activity('restore', 'rotate-ccw', 'x', paused: true)), isNull);
  });

  test('pause and cancel of an app backup go to the app queue', () async {
    final queue = _Queue(
      BackupQueueState(jobs: [_job()], activeJobId: 'manual-1'),
    );
    final container = ProviderContainer(
      overrides: [backupQueueControllerProvider.overrideWith(() => queue)],
    );
    addTearDown(container.dispose);
    final host = container.read(_hostProvider);

    await host.pauseJob('manual-1');
    await host.cancelJob('manual-1');
    expect(queue.calls, ['pause:manual-1', 'cancel:manual-1']);
  });

  test('while the app is locked Quit needs no answer', () async {
    final container = ProviderContainer(
      overrides: [appLockControllerProvider.overrideWith(_Locked.new)],
    );
    addTearDown(container.dispose);
    container.listen(appLockControllerProvider, (_, _) {});

    expect(
      await container
          .read(_hostProvider)
          .confirmQuit(const RunningWork(headline: 'x', body: 'y')),
      isTrue,
    );
  });

  test('exit asks the engine to end the process', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    // The test binding refuses the request by name. SystemNavigator.pop, which
    // Windows ignores, would pass silently.
    await expectLater(
      () => container.read(_hostProvider).exitApp(),
      throwsA(
        isA<FlutterError>().having(
          (error) => error.message,
          'message',
          contains('application exit request'),
        ),
      ),
    );
  });
}
