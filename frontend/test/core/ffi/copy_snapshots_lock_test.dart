import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

class _NoSync implements SyncClientService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(() => FFIBridge.debugSyncCallOverride = null);

  test('copying versions does not take the connection of other work', () async {
    final calls = <String>[];
    FFIBridge.debugSyncCallOverride = (name, input) {
      final request = jsonDecode(input);
      calls.add('$name ${request['path'] ?? ''}'.trim());
      return {'success': true, 'data': <String, dynamic>{}};
    };
    final first = FFIRepository(_NoSync());
    final second = FFIRepository(_NoSync());
    await first.connect('', '/backups/first');
    await second.connect('', '/backups/second');
    calls.clear();

    await first.copySnapshots(
      const SnapshotCopyRequest(
        sourceRemote: '',
        sourcePath: '/backups/first',
        sourceBackupId: 'first',
        destinationRemote: 'cloud',
        destinationPath: 'copies/first',
        destinationBackupId: 'copy',
      ),
    );

    // No "RcloneConnect /backups/first": the second one stays connected.
    expect(calls, ['ResticCopyByBackups']);
  });

  test(
    'a handle belongs to its own location when two connect at once',
    () async {
      // Someone returns to the first location while the switch to the second is
      // under way, a few steps later each time.
      for (var steps = 0; steps < 12; steps++) {
        late final FFIRepository shared;
        Future<FFIRepository>? back;
        Future<FFIRepository> goBack() async {
          for (var i = 0; i < steps; i++) {
            await null;
          }
          return shared.connectedHandle('', '/backups/first');
        }

        FFIBridge.debugSyncCallOverride = (name, input) {
          if (input.contains('second')) back ??= goBack();
          return {'success': true, 'data': <String, dynamic>{}};
        };
        shared = FFIRepository(_NoSync());
        await shared.connect('', '/backups/first');

        final second = await shared.connectedHandle('', '/backups/second');
        final first = await back!;
        expect(first.isConnectedTo('', '/backups/first'), isTrue);
        expect(second.isConnectedTo('', '/backups/second'), isTrue);
      }
    },
  );
}
