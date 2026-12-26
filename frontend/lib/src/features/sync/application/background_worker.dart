import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/bridge_platform.dart';
import '../../../core/ffi/scheduler.dart';
import '../../../core/ffi/scheduler_lifecycle.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/platform_detection.dart';
import '../../../core/vault/vault_providers.dart';
import '../../folder_sync/application/folder_sync_stop_watcher.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import 'failed_backup_notifier.dart';
import 'phone_scheduler.dart';

/// The one background task. iOS knows this name from Info.plist, and
/// AppDelegate.swift registers it.
const backgroundWorkTask = 'org.syncter.app.background-work';

/// Android stops a worker after ten minutes. What is cut off goes on at the next
/// run, with what it has uploaded.
const _workLimit = Duration(minutes: 9);

/// How often a phone may wake Syncter. The system decides the real moment.
const _wakeEvery = Duration(minutes: 15);

/// Runs scheduled backups and folder syncs while the app is closed. The phone
/// starts it in an isolate of its own.
@pragma('vm:entry-point')
void backgroundWorkDispatcher() {
  Workmanager().executeTask((_, _) async {
    WidgetsFlutterBinding.ensureInitialized();
    acquireAppDatabase();
    final container = ProviderContainer();
    try {
      await FFIBridge.configure();
      // iOS forgets a request once it starts, and may stop this run at any time.
      await scheduleBackgroundWork(container.read(phoneSchedulerProvider));
      await runBackgroundWork(container);
    } on Object catch (error) {
      // A phone that was not unlocked since it started has no key to read. The
      // next wake-up tries again; `false` would only add more tries before it.
      debugPrint('[BackgroundWork] stopped: ${error.runtimeType}');
    } finally {
      container.dispose();
      await releaseAppDatabase();
    }
    return true;
  });
}

/// Does what is due now, then returns.
@visibleForTesting
Future<void> runBackgroundWork(
  ProviderContainer container, {
  Duration limit = _workLimit,
  Duration pollEvery = const Duration(seconds: 2),
}) async {
  final started = DateTime.now();
  final phone = container.read(phoneSchedulerProvider);
  if (!await phone.hasScheduledWork()) return;
  final vault = container.read(engineVaultProvider);
  if (!(await vault.status()).open) await vault.open();
  await phone.openFolders();
  final conditions = await phone.read();
  final database = container.read(appDatabaseProvider);
  final notifications = container.read(localNotificationServiceProvider);
  if (conditions.permissionBlocked) {
    await reportFileAccessOff(database: database, notifications: notifications);
    return;
  }

  final result = await container
      .read(schedulerLifecycleProvider)
      .runOnce(
        trigger: 'worker',
        conditions: conditions,
        deadlineMs: limit.inMilliseconds,
      );
  if (result.status == 'already_running') {
    // The app is still in memory, and its own schedule does the work.
    final transport = container.read(schedulerTransportProvider);
    transport
      ..setConditions(conditions)
      ..wake();
    do {
      await Future<void>.delayed(pollEvery);
    } while (DateTime.now().difference(started) < limit &&
        _busy(await transport.readState()));
  }
  await reportFailedBackups(
    database: database,
    notifications: notifications,
    since: started.millisecondsSinceEpoch,
  );
  await reportStoppedFolderSyncs(
    database: database,
    pairs: container.read(syncPairServiceProvider),
    notifications: notifications,
    since: started.millisecondsSinceEpoch,
    seen: {},
    firstOnly: true,
  );
}

/// A queued job with an error waits for its next try, which may be hours away.
bool _busy(SchedulerState state) =>
    state.active != null || state.queued.any((job) => job.errorMessage.isEmpty);

/// Makes the background task known to the phone. Call it once at every start.
// ignore: unreachable_from_main, `lib/main.dart` calls it.
Future<void> initializeBackgroundWork() async {
  if (!isPhonePlatform()) return;
  try {
    await Workmanager().initialize(backgroundWorkDispatcher);
  } on Object catch (error) {
    debugPrint('[BackgroundWork] not set up: ${error.runtimeType}');
  }
}

/// Asks the phone to wake Syncter while something runs on a schedule, and takes
/// the request back when nothing does.
Future<void> scheduleBackgroundWork(PhoneScheduler phone) async {
  if (!isPhonePlatform()) return;
  try {
    final work = Workmanager();
    final constraints = Constraints(networkType: NetworkType.connected);
    if (!await phone.hasScheduledWork()) {
      await work.cancelByUniqueName(backgroundWorkTask);
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      await work.registerPeriodicTask(
        backgroundWorkTask,
        backgroundWorkTask,
        frequency: _wakeEvery,
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        constraints: constraints,
      );
    } else {
      await work.registerProcessingTask(
        backgroundWorkTask,
        backgroundWorkTask,
        initialDelay: _wakeEvery,
        constraints: constraints,
      );
    }
  } on Object catch (error) {
    debugPrint('[BackgroundWork] not scheduled: ${error.runtimeType}');
  }
}
