import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/app_database.dart';
import '../platform_detection.dart';
import 'scheduler.dart';
import 'scheduler_paths.dart';
import 'scheduler_transport.dart';

part 'scheduler_lifecycle.g.dart';

/// Owns the app-side Go scheduler service: starts it on desktop and stops it
/// on quit. The scheduler opens the vault with the device key itself.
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
      if (_isDesktop) {
        // The Go service opens the shared SQLite file and refuses to start
        // before it exists at the current schema, so let the app create or
        // migrate it first.
        await _ensureReady?.call();
        final result = _transport.start(paths);
        debugPrint(
          '[SchedulerLifecycle] started: ${result.status} lease ${result.lease}',
        );
      }
    } on SchedulerException catch (error) {
      debugPrint('[SchedulerLifecycle] start failed: ${error.code}');
    } on Object catch (error) {
      debugPrint('[SchedulerLifecycle] start failed: ${error.runtimeType}');
    }
  }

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
    ensureReady: isDesktop
        ? () async {
            // Opens, creates or migrates the app database the Go service reads.
            await ref.read(appDatabaseProvider).customSelect('SELECT 1').get();
          }
        : null,
  );
}
