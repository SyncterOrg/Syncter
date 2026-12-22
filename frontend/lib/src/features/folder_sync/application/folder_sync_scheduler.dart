import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/bridge_platform.dart';
import '../../../core/ffi/scheduler.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../sync/data/device_conditions.dart';
import '../../sync/domain/sync_types.dart' show NetworkConstraint;
import '../data/sync_pair_service.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import 'folder_sync_runner.dart';
import 'folder_sync_watcher.dart';

part 'folder_sync_scheduler.g.dart';

/// Periodic fallback for folder sync. Watchers will trigger the same runner
/// more often on desktop; this timer is the portable reconciliation path.
class FolderSyncScheduler {
  FolderSyncScheduler({
    required SyncPairService pairs,
    required FolderSyncRunner runner,
    DeviceConditions? conditions,
    Duration interval = const Duration(minutes: 15),
    Future<bool> Function()? schedulerLease,
    bool? isWeb,
    SchedulerTransport? transport,
    FolderSyncWatcher Function()? createWatcher,
  }) : _pairs = pairs,
       _runner = runner,
       _conditions = conditions ?? DeviceConditions(),
       _interval = interval,
       _lease = schedulerLease ?? FFIBridge.holdSchedulerLock,
       _isWeb = isWeb ?? kIsWeb,
       _transport = transport,
       _createWatcher = createWatcher ?? createFolderSyncWatcher;

  final SyncPairService _pairs;
  final FolderSyncRunner _runner;
  final DeviceConditions _conditions;
  final Duration _interval;
  final Future<bool> Function() _lease;
  final bool _isWeb;
  final SchedulerTransport? _transport;
  final FolderSyncWatcher Function() _createWatcher;

  Timer? _timer;
  bool _running = false;
  final Map<String, FolderSyncWatcher> _watchers = {};

  void start() {
    // Native platforms run timers and watchers in the Go scheduler service.
    if (!_isWeb) return;
    if (_timer != null) return;
    _timer = Timer.periodic(_interval, (_) => unawaited(runDue()));
    unawaited(_startWatchers());
    unawaited(runDue());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    for (final watcher in _watchers.values) {
      unawaited(watcher.stop());
    }
    _watchers.clear();
  }

  /// Reconciles watchers after a pair is created, edited or deleted. On
  /// native platforms the Go service owns the watchers; refresh wakes it.
  Future<void> refresh() async {
    if (!_isWeb) {
      final transport = _transport;
      if (transport != null) {
        try {
          transport.wake();
        } on SchedulerException catch (error) {
          debugPrint(
            '[FolderSyncScheduler] scheduler wake failed: ${error.code}',
          );
        } on Object catch (error) {
          debugPrint('[FolderSyncScheduler] scheduler wake failed: $error');
        }
      }
      return;
    }
    for (final watcher in _watchers.values) {
      await watcher.stop();
    }
    _watchers.clear();
    await _startWatchers();
  }

  Future<void> _startWatchers() async {
    if (!_isWeb) return;
    final pairs = await _pairs.enabledPairs();
    for (final pair in pairs) {
      if (pair.scheduleType != 'onChange') continue;
      final local = _firstLocalSource(pair);
      if (local == null || local.trim().isEmpty) continue;
      final watcher = _createWatcher();
      _watchers[pair.id] = watcher;
      await watcher.start(
        path: local,
        debounce: Duration(seconds: pair.debounceSeconds.clamp(2, 300)),
        onChange: () {
          if (_runner.isRunning(pair.id)) return;
          unawaited(() async {
            try {
              if (!await _lease()) return;
              if (await _blocked(pair) != null) return;
              await _runner.start(pair.id, trigger: 'fileChange');
            } on Object catch (error) {
              debugPrint('[FolderSyncScheduler] watcher run failed: $error');
            }
          }());
        },
      );
    }
  }

  String? _firstLocalSource(SyncPair pair) {
    for (final endpoint in pair.sources) {
      if (endpoint.kind == 'local') {
        final path = endpoint.localPath ?? endpoint.path;
        if (path.trim().isNotEmpty) return path;
      }
    }
    return null;
  }

  /// null when the pair's device rules allow a run, else a short reason.
  Future<String?> _blocked(SyncPair pair) {
    return _conditions.blockedReason(
      batteryAware: pair.batteryAware,
      chargingOnly: pair.chargingOnly,
      network: _networkConstraint(pair.networkConstraint),
    );
  }

  /// The pair stores its network rule as a wire string; unknown values mean
  /// 'any', as everywhere else in the app.
  static NetworkConstraint _networkConstraint(String value) => switch (value) {
    'wifiOnly' => NetworkConstraint.wifiOnly,
    'unmeteredOnly' => NetworkConstraint.unmeteredOnly,
    _ => NetworkConstraint.any,
  };

  Future<void> runDue() async {
    if (_running) return;
    _running = true;
    try {
      if (!await _lease()) return;
      final pairs = await _pairs.enabledPairs();
      for (final pair in pairs) {
        if (_runner.isRunning(pair.id)) continue;
        var last = await _pairs.latestRun(pair.id);
        if (last != null &&
            last.status == SyncRunStatus.running &&
            (last.heartbeatAt ?? last.startedAt).isBefore(
              DateTime.now().subtract(const Duration(seconds: 30)),
            )) {
          // No heartbeat for 30 s: the app, CLI or daemon running it crashed
          // or quit.
          last = last.copyWith(
            status: SyncRunStatus.interrupted,
            finishedAt: DateTime.now(),
          );
          await _pairs.saveRun(last);
        }
        if (pair.scheduleType == 'manual') continue;
        // Two-way needs an explicit first-run/resync trust choice; never
        // auto-resync in the background.
        if (pair.mode == SyncMode.twoWay &&
            (pair.lastRunId == null || pair.needsResync)) {
          continue;
        }
        // An interrupted run resumes now; rclone skips what it already copied.
        if (pair.scheduleType == 'interval' &&
            last?.status != SyncRunStatus.interrupted) {
          if (last != null) {
            final dueAt = last.startedAt.add(
              Duration(minutes: pair.intervalMinutes.clamp(1, 10080)),
            );
            if (DateTime.now().isBefore(dueAt)) continue;
          }
        }
        try {
          // Automatic runs only: a manual start from the UI is never gated.
          if (await _blocked(pair) != null) continue;
          await _runner.start(pair.id, trigger: 'scheduled');
        } on FolderSyncException catch (error) {
          debugPrint('[FolderSyncScheduler] ${pair.name}: ${error.message}');
        } on Object catch (error, stackTrace) {
          debugPrint(
            '[FolderSyncScheduler] ${pair.name} failed: $error\n$stackTrace',
          );
        }
      }
    } on Object catch (error, stackTrace) {
      debugPrint('[FolderSyncScheduler] scan failed: $error\n$stackTrace');
    } finally {
      _running = false;
    }
  }
}

@Riverpod(keepAlive: true)
FolderSyncScheduler folderSyncScheduler(Ref ref) {
  final scheduler = FolderSyncScheduler(
    pairs: ref.watch(syncPairServiceProvider),
    runner: ref.watch(folderSyncRunnerProvider),
    conditions: ref.watch(deviceConditionsProvider),
    isWeb: kIsWeb,
    transport: ref.watch(schedulerTransportProvider),
  );
  ref.onDispose(scheduler.stop);
  return scheduler;
}
