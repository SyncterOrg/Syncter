import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show BackupRequest;
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/ffi/scheduler_state_controller.dart';
import 'package:syncter/src/core/platform/keep_running.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/application/keep_running_jobs.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/files/application/transfer_activity.dart';

class _Jobs extends ActivityJobs {
  @override
  List<ActivityJob> build() => const [];

  void set(List<ActivityJob> jobs) => state = jobs;
}

class _Queue extends BackupQueueController {
  @override
  BackupQueueState build() => const BackupQueueState();

  void set(List<BackupQueueJob> jobs) => state = BackupQueueState(jobs: jobs);
}

class _Scheduler extends SchedulerStateController {
  @override
  SchedulerState build() => SchedulerState.initial;

  void set(Map<String, dynamic>? active) =>
      state = SchedulerState.fromJson({'active': active});
}

ActivityJob _job(
  String title, {
  String? id,
  double? fraction,
  bool paused = false,
  bool queued = false,
  bool needsAnswer = false,
}) => ActivityJob(
  id: id ?? title,
  role: ToneRole.device,
  icon: 'arrow-left-right',
  title: title,
  subtitle: '',
  fraction: fraction,
  paused: paused,
  queued: queued,
  needsAnswer: needsAnswer,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/keep_running');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <Object?>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments as Map<Object?, Object?>;
      calls.add((arguments['work'], arguments['percent']));
      return arguments['work'] != null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  ProviderContainer listening() {
    final container = ProviderContainer(
      overrides: [
        activityJobsProvider.overrideWith(_Jobs.new),
        transferActivityJobsProvider.overrideWithValue(const []),
        backupQueueControllerProvider.overrideWith(_Queue.new),
        schedulerStateControllerProvider.overrideWith(_Scheduler.new),
      ],
    );
    container.listen(keepRunningJobsProvider, (_, _) {});
    return container;
  }

  testWidgets('a phone hears of the running job, and later of the end', (
    tester,
  ) async {
    final container = listening();
    final jobs = container.read(activityJobsProvider.notifier) as _Jobs;
    Future<void> show(List<ActivityJob> now, [int seconds = 1]) async {
      jobs.set(now);
      await tester.pump(Duration(seconds: seconds));
    }

    await show([], 10);
    expect(calls, isEmpty);

    await show([
      _job('Waits', paused: true),
      _job('Backing up A', fraction: 0.421),
    ]);
    await show([_job('Backing up A', fraction: 0.424)]);
    expect(calls, [('Backing up A', 42)]);
    expect(container.read(keepRunningProvider).held, isTrue);

    // The next job of the queue starts before the phone lets go.
    await show([]);
    await show([_job('Backing up B')], 10);
    expect(calls, [('Backing up A', 42), ('Backing up B', null)]);

    await show([], 10);
    expect(calls.last, (null, null));
    expect(container.read(keepRunningProvider).held, isFalse);
    container.dispose();
  });

  testWidgets('a job that waits for an answer does not keep the phone awake', (
    tester,
  ) async {
    final container = listening();
    final jobs = container.read(activityJobsProvider.notifier) as _Jobs;
    jobs.set([_job('Copying', needsAnswer: true)]);
    await tester.pump(const Duration(seconds: 10));
    expect(calls, isEmpty);
    container.dispose();
  });

  testWidgets('a backup that tries again soon keeps running', (tester) async {
    final container = listening();
    (container.read(backupQueueControllerProvider.notifier) as _Queue).set([
      BackupQueueJob(
        id: '1',
        repository: const RepositoryConfig(id: 'r', name: 'A', path: '/a'),
        request: const BackupRequest(sources: ['/a'], backupId: 'r'),
        status: BackupQueueJobStatus.waitingToRetry,
        createdAt: DateTime(2026),
        retryAt: DateTime(2026),
      ),
    ]);
    final jobs = container.read(activityJobsProvider.notifier) as _Jobs;
    jobs.set([_job('Backing up A', id: 'backup-1', queued: true)]);
    await tester.pump(const Duration(seconds: 10));
    expect(calls, [('Backing up A', null)]);
    container.dispose();
  });

  testWidgets('scheduled work of the engine keeps running', (tester) async {
    final container = listening();
    final scheduler =
        container.read(schedulerStateControllerProvider.notifier) as _Scheduler;
    // The app's own backup, just before its row shows.
    scheduler.set({'kind': 'backup', 'title': '', 'progress': 0.1});
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isEmpty);
    scheduler.set({'kind': 'backup', 'title': 'A', 'progress': 0.42});
    await tester.pump(const Duration(seconds: 1));
    scheduler.set({'kind': 'maintenance', 'title': 'Checking A'});
    await tester.pump(const Duration(seconds: 1));
    expect(calls, [('Backing up A', 42), ('Checking A', null)]);
    container.dispose();
  });

  testWidgets('the phone is asked again when the app comes back', (
    tester,
  ) async {
    final container = listening();
    final jobs = container.read(activityJobsProvider.notifier) as _Jobs;
    jobs.set([_job('Backing up A')]);
    await tester.pump();
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(calls, [('Backing up A', null), ('Backing up A', null)]);
    container.dispose();
  });

  test('a computer is not asked', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await KeepRunning().set('Backing up A');
    expect(calls, isEmpty);
  });
}
