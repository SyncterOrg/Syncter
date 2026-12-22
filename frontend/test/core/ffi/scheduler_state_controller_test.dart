import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/scheduler_ffi.dart';
import 'package:syncter/src/core/ffi/scheduler_state_controller.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';

import '../../support/fake_scheduler_ffi.dart';

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'condition never became true');
}

Map<String, dynamic> _stateJson({bool active = false}) => {
  'running': true,
  'mode': 'desktop',
  'lease': 'held',
  'vault': {'unlocked': true, 'reason': ''},
  'active': active
      ? {
          'kind': 'backup',
          'jobId': 'job-1',
          'pairId': '',
          'repositoryId': 'repo-1',
          'title': 'Home',
          'status': 'active',
          'progress': 0.5,
          'filesDone': 5,
          'filesTotal': 10,
          'bytesDone': 50,
          'bytesTotal': 100,
          'paused': false,
        }
      : null,
  'queued': [],
  'paused': [],
  'permissionBlocked': false,
  'lastError': '',
};

/// Answers only through the background call.
class _BackgroundFfi extends FakeSchedulerFfi
    implements BackgroundSchedulerFfi {
  Completer<void> gate = Completer<void>();
  final background = <String>[];

  @override
  Future<String> invokeInBackground(String export, String? inputJson) async {
    background.add(export);
    await gate.future;
    return handlers[export]!(inputJson);
  }
}

void main() {
  test('polls away from the UI thread, and refresh reads again', () async {
    var active = false;
    final ffi = _BackgroundFfi()
      ..on('SyncterSchedulerState', (_) => schedulerOk(_stateJson(active: active)));
    final container = ProviderContainer(
      overrides: [
        schedulerTransportProvider.overrideWithValue(SchedulerTransport(ffi)),
        schedulerPollConfigProvider.overrideWithValue(
          const SchedulerPollConfig(
            activeInterval: Duration(hours: 1),
            idleInterval: Duration(hours: 1),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(
      schedulerStateControllerProvider.notifier,
    );
    await _until(() => ffi.background.length == 1);

    // Pause, resume or cancel came while an answer was on its way.
    final refreshed = controller.refresh();
    final first = ffi.gate;
    ffi.gate = Completer<void>();
    first.complete();
    await _until(() => ffi.background.length == 2);
    active = true;
    ffi.gate.complete();
    await refreshed;

    expect(container.read(schedulerStateControllerProvider).hasActiveJob, true);
    expect(ffi.calls, isEmpty);
  });

  test('polls state, maps it, and cancels its timer on dispose', () async {
    var calls = 0;
    final ffi = FakeSchedulerFfi()
      ..on('SyncterSchedulerState', (_) {
        calls++;
        return schedulerOk(_stateJson());
      });
    final container = ProviderContainer(
      overrides: [
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(ffi),
        ),
        schedulerPollConfigProvider.overrideWithValue(
          const SchedulerPollConfig(
            activeInterval: Duration(milliseconds: 5),
            idleInterval: Duration(milliseconds: 10),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(
      container.read(schedulerStateControllerProvider).running,
      isFalse,
    );
    await _until(() => calls >= 3);
    final state = container.read(schedulerStateControllerProvider);
    expect(state.running, isTrue);
    expect(state.lease, 'held');
    expect(state.vault.unlocked, isTrue);
    expect(state.active, isNull);

    final beforeDispose = calls;
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(calls, beforeDispose);
  });

  test('uses the active interval while a job runs', () async {
    var calls = 0;
    final ffi = FakeSchedulerFfi()
      ..on('SyncterSchedulerState', (_) {
        calls++;
        return schedulerOk(_stateJson(active: true));
      });
    final container = ProviderContainer(
      overrides: [
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(ffi),
        ),
        schedulerPollConfigProvider.overrideWithValue(
          const SchedulerPollConfig(
            activeInterval: Duration(milliseconds: 5),
            idleInterval: Duration(seconds: 10),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    container.read(schedulerStateControllerProvider);
    await _until(() => calls >= 4);
    final state = container.read(schedulerStateControllerProvider);
    expect(state.active!.jobId, 'job-1');
    expect(state.hasActiveJob, isTrue);
  });

  test('poll errors are swallowed and logged by code only', () async {
    final logs = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      logs.add(message ?? '');
    };
    addTearDown(() => debugPrint = previousDebugPrint);

    var calls = 0;
    final ffi = FakeSchedulerFfi()
      ..on('SyncterSchedulerState', (_) {
        calls++;
        return schedulerError('INTERNAL', message: 'private path /home/me');
      });
    final container = ProviderContainer(
      overrides: [
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(ffi),
        ),
        schedulerPollConfigProvider.overrideWithValue(
          const SchedulerPollConfig(
            activeInterval: Duration(milliseconds: 10),
            idleInterval: Duration(milliseconds: 5),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    container.read(schedulerStateControllerProvider);
    await _until(() => calls >= 2);
    expect(
      container.read(schedulerStateControllerProvider).running,
      isFalse,
    );
    expect(logs.join('\n'), contains('INTERNAL'));
    expect(logs.join('\n'), isNot(contains('/home/me')));
  });

  test('stopPolling stops future polls and startPolling resumes them', () async {
    var calls = 0;
    final ffi = FakeSchedulerFfi()
      ..on('SyncterSchedulerState', (_) {
        calls++;
        return schedulerOk(_stateJson());
      });
    final container = ProviderContainer(
      overrides: [
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(ffi),
        ),
        schedulerPollConfigProvider.overrideWithValue(
          const SchedulerPollConfig(
            activeInterval: Duration(milliseconds: 5),
            idleInterval: Duration(milliseconds: 5),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(
      schedulerStateControllerProvider.notifier,
    );
    await _until(() => calls >= 2);
    controller.stopPolling();
    final stopped = calls;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(calls, stopped);

    controller.startPolling();
    await _until(() => calls > stopped);
  });
}
