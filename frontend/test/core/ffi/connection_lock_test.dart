import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/connection_lock.dart';

void main() {
  test('calls on the connected target run together', () async {
    final lock = ConnectionLock();
    var connects = 0;
    Future<void> connect() async => connects++;

    final first = Completer<void>();
    final a = lock.use('A', connect, () => first.future);
    await pumpEventQueue();
    var secondRan = false;
    await lock.use('A', connect, () async => secondRan = true);

    expect(secondRan, isTrue, reason: 'a second call on A must not wait');
    expect(connects, 1);
    first.complete();
    await a;
  });

  test(
    'switching waits for running calls, and later calls queue behind it',
    () async {
      final lock = ConnectionLock();
      final log = <String>[];
      Future<void> Function() connect(String key) => () async {
        log.add('connect $key');
      };

      final slowA = Completer<void>();
      final a = lock.use('A', connect('A'), () async {
        log.add('A start');
        await slowA.future;
        log.add('A end');
      });
      await pumpEventQueue();
      final b = lock.use('B', connect('B'), () async => log.add('B call'));
      // Same target as the running call, but behind the queued switch.
      final a2 = lock.use('A', connect('A'), () async => log.add('A2 call'));
      await pumpEventQueue();
      expect(log, ['connect A', 'A start'], reason: 'B must wait for A');

      slowA.complete();
      await Future.wait([a, b, a2]);
      expect(log, [
        'connect A',
        'A start',
        'A end',
        'connect B',
        'B call',
        'connect A',
        'A2 call',
      ]);
      expect(lock.current, 'A');
    },
  );

  test(
    'a failed connect fails only its caller and leaves the lock usable',
    () async {
      final lock = ConnectionLock();
      await expectLater(
        lock.use('A', () async => throw StateError('offline'), () async => 1),
        throwsStateError,
      );
      expect(lock.current, isNull);
      expect(await lock.use('B', () async {}, () async => 2), 2);
      expect(lock.current, 'B');
    },
  );

  test(
    'an exclusive change runs alone and sets the connected target',
    () async {
      final lock = ConnectionLock();
      final running = Completer<void>();
      final a = lock.use('A', () async {}, () => running.future);
      await pumpEventQueue();
      var changed = false;
      final disconnect = lock.exclusive(() async {
        changed = true;
        return null;
      });
      await pumpEventQueue();
      expect(changed, isFalse, reason: 'must wait for the running call');
      running.complete();
      await Future.wait([a, disconnect]);
      expect(changed, isTrue);
      expect(lock.current, isNull);
    },
  );
}
