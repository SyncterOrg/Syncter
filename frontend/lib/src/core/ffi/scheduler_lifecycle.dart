import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/app_database.dart';
import '../platform_detection.dart';
import 'scheduler.dart';
import 'scheduler_paths.dart';
import 'scheduler_transport.dart';

part 'scheduler_lifecycle.g.dart';

/// Owns the app-side Go scheduler service: starts it with the app and stops it
/// on quit. The scheduler gets the vault from the engine when the app opens it.
class SchedulerLifecycle {
  SchedulerLifecycle({
    required SchedulerTransport transport,
    required SchedulerPathsResolver resolvePaths,
    required bool isNative,
    required bool isDesktop,
    Future<void> Function()? ensureReady,
  }) : _transport = transport,
       _resolvePaths = resolvePaths,
       _isNative = isNative,
       _isDesktop = isDesktop,
       _ensureReady = ensureReady;

  final SchedulerTransport _transport;
  final SchedulerPathsResolver _resolvePaths;
  final bool _isNative;
  final bool _isDesktop;
  final Future<void> Function()? _ensureReady;
  Future<void>? _initializing;
  bool _quitStopped = false;

  /// How long quitting waits for the running work. What is cut off after this
  /// is picked up again at the next start.
  static const stopLimit = Duration(seconds: 10);

  Future<void> initialize() {
    if (!_isNative) return Future<void>.value();
    return _initializing ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      final paths = await _resolvePaths();
      // The Go service opens the shared SQLite file and refuses to start
      // before it exists, so let the app create it first.
      await _ensureReady?.call();
      if (!_isDesktop) {
        // On a phone no work may start before the app knows that it can read
        // the folders: a half-readable folder looks as if files were deleted.
        _transport.setConditions(
          const SchedulerConditionValues(
            batteryPercent: 100,
            charging: false,
            network: 'offline',
            permissionBlocked: true,
          ),
        );
      }
      final result = _transport.start(paths);
      debugPrint(
        '[SchedulerLifecycle] started: ${result.status} lease ${result.lease}',
      );
    } on SchedulerException catch (error) {
      debugPrint('[SchedulerLifecycle] start failed: ${error.code}');
    } on Object catch (error) {
      debugPrint('[SchedulerLifecycle] start failed: ${error.runtimeType}');
    }
  }

  /// Does the work that is due now, for a phone that woke the app for it.
  Future<SchedulerRunOnceResult> runOnce({
    required String trigger,
    SchedulerConditionValues? conditions,
    int deadlineMs = 0,
  }) async {
    final paths = await _resolvePaths();
    return _transport.runOnce(
      trigger: trigger,
      conditions: conditions,
      deadlineMs: deadlineMs,
      paths: paths,
    );
  }

  Future<void> stop({String reason = 'quit'}) async {
    if (!_isNative) return;
    if (reason == 'quit') {
      if (_quitStopped) return;
      _quitStopped = true;
    }
    try {
      await _transport.stop(reason: reason).timeout(stopLimit);
    } on SchedulerException catch (error) {
      debugPrint('[SchedulerLifecycle] stop failed: ${error.code}');
    } on Object catch (error) {
      debugPrint('[SchedulerLifecycle] stop failed: ${error.runtimeType}');
    }
  }
}

@Riverpod(keepAlive: true)
SchedulerLifecycle schedulerLifecycle(Ref ref) {
  final isDesktop = !kIsWeb && isDesktopPlatform();
  return SchedulerLifecycle(
    transport: ref.watch(schedulerTransportProvider),
    resolvePaths: ref.watch(schedulerPathsResolverProvider),
    isNative: !kIsWeb,
    isDesktop: isDesktop,
    ensureReady: () async {
      // Opens or creates the app database the Go service reads.
      await ref.read(appDatabaseProvider).customSelect('SELECT 1').get();
    },
  );
}
