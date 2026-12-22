import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'scheduler.dart';
import 'scheduler_transport.dart';

part 'scheduler_state_controller.g.dart';

@immutable
class SchedulerPollConfig {
  const SchedulerPollConfig({
    this.activeInterval = const Duration(seconds: 1),
    this.idleInterval = const Duration(seconds: 5),
  });

  final Duration activeInterval;
  final Duration idleInterval;
}

@Riverpod(keepAlive: true)
SchedulerPollConfig schedulerPollConfig(Ref ref) => const SchedulerPollConfig();

/// Polls the Go scheduler snapshot for the menu and Activity.
@Riverpod(keepAlive: true)
class SchedulerStateController extends _$SchedulerStateController {
  Timer? _timer;
  SchedulerTransport? _transport;
  SchedulerPollConfig? _config;
  Future<void>? _inFlight;
  bool _started = false;
  bool _disposed = false;

  @override
  SchedulerState build() {
    _disposed = false;
    _started = false;
    _inFlight = null;
    _timer?.cancel();
    _timer = null;

    final transport = ref.watch(schedulerTransportProvider);
    final config = ref.watch(schedulerPollConfigProvider);
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _timer = null;
    });

    if (kIsWeb) return SchedulerState.initial;
    _transport = transport;
    _config = config;
    _started = true;
    _schedule(Duration.zero);
    return SchedulerState.initial;
  }

  void stopPolling() {
    _timer?.cancel();
    _timer = null;
    _started = false;
  }

  void startPolling() {
    if (kIsWeb || _disposed || _transport == null) return;
    _timer?.cancel();
    _timer = null;
    _started = true;
    _schedule(Duration.zero);
  }

  /// Polls now and restarts the timer with the interval for the new state.
  Future<void> refresh() async {
    if (kIsWeb || _disposed || _transport == null) return;
    _timer?.cancel();
    _timer = null;
    _started = true;
    // An answer already on its way may be older than the change behind this.
    await _inFlight;
    if (_disposed || !_started) return;
    await _poll();
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (_disposed || !_started) return;
    _timer = Timer(delay, () {
      _timer = null;
      unawaited(_poll());
    });
  }

  Future<void> _poll() =>
      _inFlight ??= _read().whenComplete(() => _inFlight = null);

  Future<void> _read() async {
    if (_disposed || !_started) return;
    try {
      final next = await _transport!.readState();
      if (_disposed || !_started) return;
      state = next;
    } on SchedulerException catch (error) {
      if (!_disposed) {
        debugPrint('[SchedulerState] poll failed: ${error.code}');
      }
    } on Object catch (error) {
      if (!_disposed) {
        debugPrint('[SchedulerState] poll failed: ${error.runtimeType}');
      }
    }
    if (_disposed || !_started) return;
    final config = _config!;
    final interval = state.hasActiveJob
        ? config.activeInterval
        : config.idleInterval;
    _schedule(interval);
  }
}
