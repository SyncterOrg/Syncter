import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/ffi/scheduler_ffi.dart';
import 'package:syncter/src/core/ffi/scheduler_lifecycle.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';

import '../../support/fake_scheduler_ffi.dart';

const _paths = SchedulerPaths(
  dataDir: '/support',
  databasePath: '/support/syncter.sqlite',
  vaultPath: '/support/syncter-vault.json',
  cacheDir: '/cache/restic',
  tempDir: '/tmp/restic',
);

class _StuckFfi extends FakeSchedulerFfi implements BackgroundSchedulerFfi {
  @override
  Future<String> invokeInBackground(String export, String? inputJson) =>
      Completer<String>().future;
}

void main() {
  late FakeSchedulerFfi ffi;

  setUp(() {
    ffi = FakeSchedulerFfi()
      ..on(
        'SyncterSchedulerStart',
        (_) => schedulerOk({'status': 'started', 'lease': 'held'}),
      )
      ..on(
        'SyncterSchedulerStop',
        (_) => schedulerOk({'stopped': true, 'reason': 'quit'}),
      )
      ..on(
        'SyncterSchedulerRunOnce',
        (_) => schedulerOk({'status': 'completed', 'ran': 0}),
      )
      ..on(
        'SyncterSchedulerSetConditions',
        (_) => schedulerOk({'updated': true}),
      );
  });

  SchedulerLifecycle lifecycle({
    bool isNative = true,
    bool isDesktop = true,
    Future<void> Function()? ensureReady,
  }) {
    return SchedulerLifecycle(
      transport: SchedulerTransport(ffi),
      resolvePaths: () async => _paths,
      isNative: isNative,
      isDesktop: isDesktop,
      ensureReady: ensureReady,
    );
  }

  test(
    'app start starts the desktop service without a key in the call',
    () async {
      await lifecycle().initialize();

      final start = ffi.callsFor('SyncterSchedulerStart').single;
      expect(decodeSchedulerInput(start.input), {
        'data_dir': '/support',
        'database_path': '/support/syncter.sqlite',
        'vault_path': '/support/syncter-vault.json',
        'cache_dir': '/cache/restic',
        'temp_dir': '/tmp/restic',
      });
      // The engine hands the service the vault once the app opened it.
      expect(ffi.callsFor('SyncterSchedulerSetVault'), isEmpty);
      expect(ffi.callsFor('SyncterSchedulerClearVault'), isEmpty);
    },
  );

  test(
    'a phone starts the service, but no work before its folders open',
    () async {
      await lifecycle(isDesktop: false).initialize();
      expect(ffi.calls.map((call) => call.export), [
        'SyncterSchedulerSetConditions',
        'SyncterSchedulerStart',
      ]);
      expect(
        decodeSchedulerInput(ffi.calls.first.input),
        containsPair('permission_blocked', true),
      );
    },
  );

  test('web lifecycle is a no-op', () async {
    await lifecycle(isNative: false, isDesktop: false).initialize();
    expect(ffi.calls, isEmpty);
  });

  test('prepares the database before starting the desktop loop', () async {
    final order = <String>[];
    ffi.on('SyncterSchedulerStart', (_) {
      order.add('start');
      return schedulerOk({'status': 'started', 'lease': 'held'});
    });
    await lifecycle(
      ensureReady: () async {
        order.add('ready');
      },
    ).initialize();
    expect(order, ['ready', 'start']);
  });

  testWidgets('quitting does not wait for ever for running work', (
    tester,
  ) async {
    final service = SchedulerLifecycle(
      transport: SchedulerTransport(_StuckFfi()),
      resolvePaths: () async => _paths,
      isNative: true,
      isDesktop: true,
    );
    var stopped = false;
    unawaited(service.stop().then((_) => stopped = true));
    await tester.pump(const Duration(seconds: 9));
    expect(stopped, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(stopped, isTrue);
  });

  test('stop(quit) reaches the service only once', () async {
    final service = lifecycle();
    await service.initialize();
    await service.stop(reason: 'quit');
    await service.stop(reason: 'quit');
    expect(ffi.callsFor('SyncterSchedulerStop'), hasLength(1));
  });

  test(
    'stop sends quit and runOnce passes resolved paths and permission_blocked',
    () async {
      final service = lifecycle();
      await service.stop();
      expect(
        decodeSchedulerInput(ffi.callsFor('SyncterSchedulerStop').single.input),
        {'reason': 'quit'},
      );

      final result = await service.runOnce(
        trigger: 'appOpen',
        conditions: const SchedulerConditionValues(
          batteryPercent: 55,
          charging: true,
          network: 'wifi',
          permissionBlocked: true,
        ),
        deadlineMs: 1000,
      );
      expect(result.status, 'completed');
      expect(decodeSchedulerInput(ffi.calls.last.input), {
        'trigger': 'appOpen',
        'conditions': {
          'battery_percent': 55,
          'charging': true,
          'network': 'wifi',
          'permission_blocked': true,
        },
        'deadline_ms': 1000,
        'data_dir': '/support',
        'database_path': '/support/syncter.sqlite',
        'vault_path': '/support/syncter-vault.json',
        'cache_dir': '/cache/restic',
        'temp_dir': '/tmp/restic',
      });
    },
  );
}
