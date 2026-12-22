import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';

import '../../support/fake_scheduler_ffi.dart';

void main() {
  late FakeSchedulerFfi ffi;
  late SchedulerTransport transport;

  setUp(() {
    ffi = FakeSchedulerFfi();
    transport = SchedulerTransport(ffi);
  });

  test('start sends paths and mode and maps its result', () {
    ffi.on(
      'SyncterSchedulerStart',
      (_) => schedulerOk({'status': 'started', 'lease': 'held'}),
    );
    const paths = SchedulerPaths(
      dataDir: '/data',
      databasePath: '/data/syncter.sqlite',
      vaultPath: '/data/vault.json',
      cacheDir: '/cache/restic',
      tempDir: '/tmp/restic',
    );

    final result = transport.start(paths, mode: 'worker');

    expect(result.status, 'started');
    expect(result.lease, 'held');
    final call = ffi.calls.single;
    expect(call.export, 'SyncterSchedulerStart');
    expect(decodeSchedulerInput(call.input), {
      'data_dir': '/data',
      'database_path': '/data/syncter.sqlite',
      'vault_path': '/data/vault.json',
      'cache_dir': '/cache/restic',
      'temp_dir': '/tmp/restic',
      'mode': 'worker',
    });
  });

  test('start omits empty optional paths and maps waiting lease', () {
    ffi.on(
      'SyncterSchedulerStart',
      (_) => schedulerOk({'status': 'waiting_for_lease', 'lease': 'waiting'}),
    );
    final result = transport.start(
      const SchedulerPaths(dataDir: '/data', databasePath: '/db'),
    );
    expect(result.status, 'waiting_for_lease');
    expect(result.lease, 'waiting');
    expect(decodeSchedulerInput(ffi.calls.single.input), {
      'data_dir': '/data',
      'database_path': '/db',
      'mode': 'desktop',
    });
  });

  test('stop maps its result and sends reason', () async {
    ffi.on(
      'SyncterSchedulerStop',
      (_) => schedulerOk({'stopped': true, 'reason': 'quit'}),
    );
    final result = await transport.stop(reason: 'quit');
    expect(result.stopped, isTrue);
    expect(result.reason, 'quit');
    expect(decodeSchedulerInput(ffi.calls.single.input), {'reason': 'quit'});
  });

  test('wake sends an empty object and maps its result', () {
    ffi.on(
      'SyncterSchedulerWake',
      (_) => schedulerOk({'woken': true}),
    );
    final result = transport.wake();
    expect(result.woken, isTrue);
    expect(ffi.calls.single.export, 'SyncterSchedulerWake');
    expect(decodeSchedulerInput(ffi.calls.single.input), isEmpty);
  });

  test('runOnce sends conditions, permission_blocked, deadline and paths', () {
    ffi.on(
      'SyncterSchedulerRunOnce',
      (_) => schedulerOk({
        'status': 'interrupted',
        'reason': 'deadline',
        'ran': 1,
      }),
    );
    const paths = SchedulerPaths(
      dataDir: '/data',
      databasePath: '/data/syncter.sqlite',
      vaultPath: '/data/vault.json',
      cacheDir: '/cache/restic',
      tempDir: '/tmp/restic',
    );
    final result = transport.runOnce(
      trigger: 'worker',
      conditions: const SchedulerConditionValues(
        batteryPercent: 42,
        charging: false,
        network: 'cellular',
        permissionBlocked: true,
      ),
      deadlineMs: 540000,
      paths: paths,
    );
    expect(result.status, 'interrupted');
    expect(result.reason, 'deadline');
    expect(result.ran, 1);
    expect(decodeSchedulerInput(ffi.calls.single.input), {
      'trigger': 'worker',
      'conditions': {
        'battery_percent': 42,
        'charging': false,
        'network': 'cellular',
        'permission_blocked': true,
      },
      'deadline_ms': 540000,
      'data_dir': '/data',
      'database_path': '/data/syncter.sqlite',
      'vault_path': '/data/vault.json',
      'cache_dir': '/cache/restic',
      'temp_dir': '/tmp/restic',
    });
  });

  test('runOnce without conditions or paths omits optional fields', () {
    ffi.on(
      'SyncterSchedulerRunOnce',
      (_) => schedulerOk({'status': 'vault_locked', 'ran': 0}),
    );
    final result = transport.runOnce(trigger: 'scheduled');
    expect(result.status, 'vault_locked');
    expect(result.reason, '');
    expect(result.ran, 0);
    expect(decodeSchedulerInput(ffi.calls.single.input), {
      'trigger': 'scheduled',
    });
  });

  test('state maps the full snapshot', () {
    ffi.on(
      'SyncterSchedulerState',
      (_) => schedulerOk({
        'running': true,
        'mode': 'desktop',
        'lease': 'held',
        'vault': {'unlocked': true, 'reason': ''},
        'active': {
          'kind': 'backup',
          'jobId': 'job-1',
          'pairId': '',
          'repositoryId': 'repo-1',
          'title': 'Home',
          'status': 'active',
          'progress': 0.42,
          'filesDone': 10,
          'filesTotal': 100,
          'bytesDone': 1024,
          'bytesTotal': 4096,
          'paused': false,
        },
        'queued': [
          {
            'jobId': 'job-2',
            'repositoryId': 'repo-1',
            'repositoryName': 'Home',
            'triggerType': 'scheduled',
            'status': 'queued',
            'progress': 0.0,
            'createdAt': 1760000000000,
            'errorMessage': '',
          },
        ],
        'paused': [
          {
            'jobId': 'job-3',
            'repositoryId': 'repo-2',
            'repositoryName': 'Photos',
            'triggerType': 'onAppOpen',
            'status': 'paused',
            'progress': 0.5,
            'createdAt': 1760000000001,
            'errorMessage': 'paused',
          },
        ],
        'permissionBlocked': true,
        'lastError': 'last',
      }),
    );
    final state = transport.state();
    expect(ffi.calls.single.input, isNull);
    expect(state.running, isTrue);
    expect(state.mode, 'desktop');
    expect(state.lease, 'held');
    expect(state.leaseHeld, isTrue);
    expect(state.vault.unlocked, isTrue);
    expect(state.vault.reason, '');
    expect(state.vault.keyOffPending, isFalse);
    expect(state.permissionBlocked, isTrue);
    expect(state.lastError, 'last');
    final active = state.active!;
    expect(active.kind, 'backup');
    expect(active.isBackup, isTrue);
    expect(active.jobId, 'job-1');
    expect(active.pairId, '');
    expect(active.repositoryId, 'repo-1');
    expect(active.title, 'Home');
    expect(active.status, 'active');
    expect(active.progress, 0.42);
    expect(active.filesDone, 10);
    expect(active.filesTotal, 100);
    expect(active.bytesDone, 1024);
    expect(active.bytesTotal, 4096);
    expect(active.paused, isFalse);
    expect(state.queued.single.jobId, 'job-2');
    expect(state.queued.single.repositoryName, 'Home');
    expect(state.queued.single.createdAt, 1760000000000);
    expect(state.paused.single.jobId, 'job-3');
    expect(state.paused.single.progress, 0.5);
    expect(state.paused.single.errorMessage, 'paused');
  });

  test('state maps an idle snapshot and key-off pending vault', () {
    ffi.on(
      'SyncterSchedulerState',
      (_) => schedulerOk({
        'running': false,
        'mode': 'desktop',
        'lease': 'waiting',
        'vault': {'unlocked': true, 'reason': 'key_off_pending'},
        'active': null,
        'queued': [],
        'paused': [],
        'permissionBlocked': false,
        'lastError': '',
      }),
    );
    final state = transport.state();
    expect(state.running, isFalse);
    expect(state.leaseHeld, isFalse);
    expect(state.active, isNull);
    expect(state.queued, isEmpty);
    expect(state.paused, isEmpty);
    expect(state.vault.keyOffPending, isTrue);
  });

  test('pause maps single and all results', () {
    ffi.on(
      'SyncterSchedulerPause',
      (input) {
        final json = decodeSchedulerInput(input)!;
        if (json['all'] == true) return schedulerOk({'paused': 3});
        return schedulerOk({'paused': true, 'jobId': json['jobId']});
      },
    );
    final single = transport.pause(jobId: 'job-1');
    expect(single.paused, isTrue);
    expect(single.jobId, 'job-1');
    expect(single.pausedCount, isNull);
    expect(decodeSchedulerInput(ffi.calls[0].input), {'jobId': 'job-1'});

    final all = transport.pause(all: true);
    expect(all.paused, isTrue);
    expect(all.pausedCount, 3);
    expect(decodeSchedulerInput(ffi.calls[1].input), {'all': true});
  });

  test('resume, cancel, release, conditions and cancelBackupJob map', () {
    ffi.on(
      'SyncterSchedulerResume',
      (input) => schedulerOk({
        'resumed': true,
        'jobId': decodeSchedulerInput(input)!['jobId'],
      }),
    );
    ffi.on(
      'SyncterSchedulerCancel',
      (input) => schedulerOk({
        'cancelled': true,
        'jobId': decodeSchedulerInput(input)!['jobId'],
        'kind': 'folderSync',
      }),
    );
    ffi.on(
      'SyncterSchedulerReleaseBackupSlot',
      (input) => schedulerOk({
        'released': true,
        'jobId': decodeSchedulerInput(input)!['jobId'],
      }),
    );
    ffi.on(
      'SyncterSchedulerSetConditions',
      (_) => schedulerOk({'updated': true}),
    );
    ffi.on(
      'SyncterCancelBackupJob',
      (_) => schedulerOk({'cancelled': true}),
    );

    final resumed = transport.resume('job-1');
    expect(resumed.resumed, isTrue);
    expect(resumed.jobId, 'job-1');

    final cancelled = transport.cancel('pair-1');
    expect(cancelled.cancelled, isTrue);
    expect(cancelled.jobId, 'pair-1');
    expect(cancelled.kind, 'folderSync');

    final released = transport.releaseBackupSlot('manual-1');
    expect(released.released, isTrue);
    expect(released.jobId, 'manual-1');

    final conditions = transport.setConditions(
      const SchedulerConditionValues(
        batteryPercent: 80,
        charging: true,
        network: 'ethernet',
      ),
    );
    expect(conditions.updated, isTrue);
    expect(
      decodeSchedulerInput(ffi.callsFor('SyncterSchedulerSetConditions').single.input),
      {
        'battery_percent': 80,
        'charging': true,
        'network': 'ethernet',
        'permission_blocked': false,
      },
    );

    final cancelJob = transport.cancelBackupJob('manual-1');
    expect(cancelJob.cancelled, isTrue);
  });

  test('setVault sends base64 key and maps result without logging it', () {
    final logs = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      logs.add(message ?? '');
    };
    addTearDown(() => debugPrint = previousDebugPrint);

    final key = List<int>.generate(32, (index) => index + 1);
    final expectedB64 = base64Encode(key);
    ffi.on(
      'SyncterSchedulerSetVault',
      (_) => schedulerOk({
        'vault': {'unlocked': true, 'reason': ''},
        'vaultPath': '/data/vault.json',
      }),
    );
    final result = transport.setVault(
      vaultPath: '/data/vault.json',
      vaultKey: key,
    );
    expect(result.vault.unlocked, isTrue);
    expect(result.vaultPath, '/data/vault.json');
    final input = decodeSchedulerInput(ffi.calls.single.input)!;
    expect(input['vault_path'], '/data/vault.json');
    expect(input['vault_key_b64'], expectedB64);
    expect(logs.join(), isNot(contains(expectedB64)));
  });

  test('setVault rejects a key that is not 32 bytes without logging it', () {
    final logs = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      logs.add(message ?? '');
    };
    addTearDown(() => debugPrint = previousDebugPrint);

    final short = base64Encode([1, 2, 3]);
    expect(
      () => transport.setVault(vaultPath: '/vault', vaultKey: [1, 2, 3]),
      throwsA(
        isA<SchedulerException>().having(
          (error) => error.code,
          'code',
          SchedulerErrorCodes.invalidInput,
        ),
      ),
    );
    expect(ffi.calls, isEmpty);
    expect(logs.join(), isNot(contains(short)));
  });

  test('clearVault and acquireBackupSlot map success', () {
    ffi.on(
      'SyncterSchedulerClearVault',
      (_) => schedulerOk({'cleared': false, 'pending': true}),
    );
    ffi.on(
      'SyncterSchedulerAcquireBackupSlot',
      (_) => schedulerOk({
        'acquired': true,
        'owner': {'kind': 'manual', 'jobId': 'manual-1', 'acquiredAt': 12},
      }),
    );
    final cleared = transport.clearVault();
    expect(cleared.cleared, isFalse);
    expect(cleared.pending, isTrue);
    expect(decodeSchedulerInput(ffi.calls.single.input), <String, dynamic>{});

    final acquired = transport.acquireBackupSlot(
      jobId: 'manual-1',
      waitMs: 500,
    );
    expect(acquired.acquired, isTrue);
    expect(acquired.owner!.kind, 'manual');
    expect(acquired.owner!.jobId, 'manual-1');
    expect(acquired.owner!.acquiredAt, 12);
    expect(decodeSchedulerInput(ffi.calls.last.input), {
      'jobId': 'manual-1',
      'wait_ms': 500,
    });
  });

  test('error envelopes keep contract codes and slot owners', () {
    const codes = [
      SchedulerErrorCodes.invalidInput,
      SchedulerErrorCodes.internal,
      SchedulerErrorCodes.notConfigured,
      SchedulerErrorCodes.notFound,
      SchedulerErrorCodes.notPausable,
      SchedulerErrorCodes.notResumable,
      SchedulerErrorCodes.notCancellable,
      SchedulerErrorCodes.vaultBadCredentials,
      SchedulerErrorCodes.vaultCorrupt,
      SchedulerErrorCodes.vaultUninitialized,
      SchedulerErrorCodes.vaultConflict,
    ];
    for (final code in codes) {
      ffi.handlers.clear();
      ffi.on('SyncterSchedulerResume', (_) => schedulerError(code, message: 'm'));
      expect(
        () => transport.resume('job'),
        throwsA(
          isA<SchedulerException>()
              .having((error) => error.code, 'code', code)
              .having((error) => error.message, 'message', 'm')
              .having((error) => error.exitCode, 'exit code', 1),
        ),
      );
    }

    ffi.handlers.clear();
    ffi.on(
      'SyncterSchedulerAcquireBackupSlot',
      (_) => schedulerError(
        SchedulerErrorCodes.backupBusy,
        message: 'a backup is already running',
        data: {
          'owner': {'kind': 'scheduled', 'jobId': 'sched-1', 'acquiredAt': 9},
        },
      ),
    );
    expect(
      () => transport.acquireBackupSlot(jobId: 'manual-1'),
      throwsA(
        isA<SchedulerException>()
            .having((error) => error.isBackupBusy, 'busy', isTrue)
            .having((error) => error.owner!.jobId, 'owner', 'sched-1')
            .having((error) => error.owner!.kind, 'kind', 'scheduled'),
      ),
    );

    ffi.handlers.clear();
    ffi.on(
      'SyncterSchedulerReleaseBackupSlot',
      (_) => schedulerError(
        SchedulerErrorCodes.notOwner,
        message: 'not owner',
        data: {'owner': null},
      ),
    );
    expect(
      () => transport.releaseBackupSlot('manual-1'),
      throwsA(
        isA<SchedulerException>()
            .having((error) => error.isNotOwner, 'not owner', isTrue)
            .having((error) => error.owner, 'owner', isNull)
            .having((error) => error.data?['owner'], 'data owner', isNull),
      ),
    );

    ffi.handlers.clear();
    ffi.on(
      'SyncterCancelBackupJob',
      (_) => schedulerError(SchedulerErrorCodes.notRunning, message: 'none'),
    );
    expect(
      () => transport.cancelBackupJob('manual-1'),
      throwsA(
        isA<SchedulerException>().having(
          (error) => error.code,
          'code',
          SchedulerErrorCodes.notRunning,
        ),
      ),
    );
  });

  test('malformed envelopes and FFI failures map to client errors', () {
    ffi.on('SyncterSchedulerState', (_) => 'not json');
    expect(
      () => transport.state(),
      throwsA(
        isA<SchedulerException>().having(
          (error) => error.code,
          'code',
          SchedulerErrorCodes.invalidResponse,
        ),
      ),
    );

    ffi.handlers.clear();
    ffi.on('SyncterSchedulerState', (_) => '[]');
    expect(
      () => transport.state(),
      throwsA(
        isA<SchedulerException>().having(
          (error) => error.code,
          'code',
          SchedulerErrorCodes.invalidResponse,
        ),
      ),
    );

    ffi.handlers.clear();
    ffi.on('SyncterSchedulerState', (_) => schedulerError('INTERNAL'));
    expect(
      () {
        ffi.handlers.clear();
        return transport.state();
      },
      throwsA(
        isA<SchedulerException>().having(
          (error) => error.code,
          'code',
          SchedulerErrorCodes.ffiError,
        ),
      ),
    );
  });
}
