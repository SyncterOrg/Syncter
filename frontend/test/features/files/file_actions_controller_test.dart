import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/files/application/file_actions_controller.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/transfer_queue.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/file_actions.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/transfer_job.dart';

import 'files_test_support.dart';

/// Places the fake engine knows: a local folder, a plain S3 connection, a
/// read-only storage and a Drive connection.
Map<String, dynamic> _resolveAnswers() => {
  'local:home': locationJson('local:home', capabilities: localCaps),
  'local:home/a.txt': locationJson('local:home/a.txt', capabilities: localCaps),
  'other:ro/a.txt': locationJson(
    'other:ro/a.txt',
    kind: 'conn',
    backend: 'other',
    capabilities: readOnlyCaps,
  ),
  'conn:s3': locationJson(
    'conn:s3',
    kind: 'conn',
    backend: 's3',
    capabilities: plainS3Caps,
  ),
  'conn:s3/a.txt': locationJson(
    'conn:s3/a.txt',
    kind: 'conn',
    backend: 's3',
    capabilities: plainS3Caps,
  ),
  'other:ro/': locationJson(
    'other:ro/',
    kind: 'conn',
    backend: 'other',
    capabilities: readOnlyCaps,
  ),
  'conn:drive': locationJson(
    'conn:drive',
    kind: 'conn',
    backend: 'drive',
    capabilities: driveCaps,
  ),
};

FakeEngine _engine() => FakeEngine({
  'resolve': (payload) {
    final id = jsonDecode(payload)['id'] as String;
    final answer = _resolveAnswers()[id];
    return answer == null
        ? failEnvelope('UNKNOWN_LOCATION')
        : okEnvelope(answer);
  },
  'newFolder': (_) => okEnvelope({
    'id': 'conn:s3/Trip',
    'name': 'Trip',
    'path': 'Trip',
    'is_folder': true,
  }),
  'rename': (_) => okEnvelope({
    'id': 'local:home/b.txt',
    'name': 'b.txt',
    'path': 'b.txt',
    'is_folder': false,
  }),
  'transfersAdd': (_) => okEnvelope(jobJson('job1', kind: 'copy')),
});

ProviderContainer _container(FakeEngine engine) {
  final database = AppDatabase.test(NativeDatabase.memory());
  addTearDown(database.close);
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      locationsServiceProvider.overrideWithValue(
        LocationsService(engine.invoke),
      ),
      fileActionsServiceProvider.overrideWithValue(
        FileActionsService(engine.invoke),
      ),
      transfersServiceProvider.overrideWithValue(
        TransfersService(engine.invoke),
      ),
    ],
  );
  // Keep the auto-disposed notifiers alive for the length of the test.
  container.listen(transferQueueProvider, (_, _) {});
  container.listen(fileActionsControllerProvider, (_, _) {});
  addTearDown(container.dispose);
  return container;
}

final _entry = FileEntry(
  id: 'local:home/a.txt',
  name: 'a.txt',
  path: 'a.txt',
  isFolder: false,
  size: 10,
);

const _places = (from: 'Home', to: 'Work S3');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('actions by capability', () {
    test(
      'New folder on a read-only storage is refused before the engine',
      () async {
        final engine = _engine();
        final controller = _container(engine)
            .read(fileActionsControllerProvider.notifier);

        await expectLater(
          controller.newFolder(parentId: 'other:ro/', name: 'Trip'),
          throwsA(
            isA<ActionDenied>().having(
              (e) => e.action,
              'action',
              FileAction.newFolder,
            ),
          ),
        );
        expect(engine.callsTo('newFolder'), isEmpty);
      },
    );

    test(
      'New folder on S3 calls the engine and refreshes nothing else',
      () async {
        final engine = _engine();
        final controller = _container(engine)
            .read(fileActionsControllerProvider.notifier);

        final folder = await controller.newFolder(
          parentId: 'conn:s3',
          name: 'Trip',
        );

        expect(folder.name, 'Trip');
        expect(engine.callsTo('newFolder'), hasLength(1));
      },
    );

    test('rename on a local file calls the engine', () async {
      final engine = _engine();
      final controller = _container(engine)
          .read(fileActionsControllerProvider.notifier);

      final renamed = await controller.rename(
        entry: _entry,
        parentId: 'local:home',
        name: 'b.txt',
      );

      expect(renamed.name, 'b.txt');
      expect(engine.callsTo('rename'), hasLength(1));
    });

    test('delete on a read-only storage is refused', () async {
      final engine = _engine();
      final controller = _container(engine)
          .read(fileActionsControllerProvider.notifier);
      final remote = FileEntry(
        id: 'other:ro/a.txt',
        name: 'a.txt',
        path: 'a.txt',
        isFolder: false,
        size: 1,
      );

      await expectLater(
        controller.delete(entry: remote, parentId: 'other:ro/'),
        throwsA(isA<ActionDenied>()),
      );
      expect(engine.callsTo('delete'), isEmpty);
    });

    test('a copy into a read-only storage is refused', () async {
      final engine = _engine();
      final controller = _container(engine)
          .read(fileActionsControllerProvider.notifier);

      await expectLater(
        controller.transfer(
          entry: _entry,
          destFolderId: 'other:ro/',
          move: false,
          places: _places,
        ),
        throwsA(
          isA<ActionDenied>().having(
            (e) => e.action,
            'action',
            FileAction.copyTo,
          ),
        ),
      );
      expect(engine.callsTo('transfersAdd'), isEmpty);
    });

    test('a copy starts a copy job and remembers the place names', () async {
      final engine = _engine();
      final container = _container(engine);
      final job = await container
          .read(fileActionsControllerProvider.notifier)
          .transfer(
            entry: _entry,
            destFolderId: 'conn:s3',
            move: false,
            places: _places,
          );

      expect(job.kind, TransferKind.copy);
      expect(jsonDecode(engine.callsTo('transfersAdd').single.payload), {
        'kind': 'copy',
        'source': 'local:home/a.txt',
        'dest': 'conn:s3',
      });
      expect(
        container.read(transferQueueProvider.notifier).placesOf('job1'),
        _places,
      );
    });

    test('a move into Drive is allowed: Drive keeps its own trash', () async {
      final engine = _engine();
      final controller = _container(engine)
          .read(fileActionsControllerProvider.notifier);

      await controller.transfer(
        entry: _entry,
        destFolderId: 'conn:drive',
        move: true,
        places: _places,
      );

      expect(
        jsonDecode(engine.callsTo('transfersAdd').single.payload)['kind'],
        'move',
      );
    });
  });

  group('transfer queue', () {
    test('pause and resume reflect the engine state after each call', () async {
      var state = 'running';
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({
          'jobs': [jobJson('job1', state: state)],
        }),
        'transfersPause': (_) {
          state = 'paused';
          return okEnvelope();
        },
        'transfersResume': (_) {
          state = 'queued';
          return okEnvelope();
        },
      });
      final container = _container(engine);
      final queue = container.read(transferQueueProvider.notifier);
      await container.read(transferQueueProvider.future);

      await queue.pause('job1');
      expect(
        container.read(transferQueueProvider).value!.single.state,
        TransferState.paused,
      );

      await queue.resume('job1');
      expect(
        container.read(transferQueueProvider).value!.single.state,
        TransferState.queued,
      );
    });

    test('a pause shows as pausing until the job stops running', () async {
      var state = 'running';
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({
          'jobs': [jobJson('job1', state: state)],
        }),
      });
      final container = _container(engine);
      final queue = container.read(transferQueueProvider.notifier);
      await container.read(transferQueueProvider.future);

      await queue.pause('job1');
      expect(queue.isPausing('job1'), isTrue);

      state = 'paused';
      await queue.refresh();
      expect(queue.isPausing('job1'), isFalse);
    });

    test('an unchanged list is not sent to the screens again', () async {
      var state = 'running';
      var bytes = 10;
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({
          'jobs': [
            jobJson(
              'job1',
              state: state,
              bytesDone: bytes,
              bytesTotal: 100,
              clash: clashJson(),
            ),
          ],
        }),
      });
      final container = _container(engine);
      final queue = container.read(transferQueueProvider.notifier);
      await container.read(transferQueueProvider.future);
      var sent = 0;
      container.listen(transferQueueProvider, (_, _) => sent++);

      await queue.refresh();
      await queue.refresh();
      expect(sent, 0);

      bytes = 20;
      await queue.refresh();
      await container.pump();
      expect(sent, 1);
      expect(container.read(transferQueueProvider).value!.single.bytesDone, 20);

      // The screens show "pausing" while the job itself is still the same.
      await queue.pause('job1');
      await container.pump();
      expect(sent, 2);

      state = 'paused';
      await queue.refresh();
      await container.pump();
      expect(sent, 3);
    });

    test('a failed job is retried and a job is cancelled', () async {
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({
          'jobs': [jobJson('job1', state: 'failed', errorMessage: 'Stopped')],
        }),
      });
      final container = _container(engine);
      final queue = container.read(transferQueueProvider.notifier);
      await container.read(transferQueueProvider.future);

      await queue.retry('job1');
      await queue.cancel('job1');

      expect(
        engine.calls.map((call) => call.method),
        containsAllInOrder(['transfersRetry', 'transfersCancel']),
      );
    });

    test('answer passes the choice and apply-to-rest on', () async {
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({
          'jobs': [jobJson('job1', state: 'needs_answer', clash: clashJson())],
        }),
      });
      final container = _container(engine);
      final queue = container.read(transferQueueProvider.notifier);
      await container.read(transferQueueProvider.future);

      await queue.answer(
        'job1',
        ClashAnswer.skip,
        target: 'conn:abc/brief.pdf',
        applyToRest: true,
      );

      expect(jsonDecode(engine.callsTo('transfersAnswer').single.payload), {
        'id': 'job1',
        'target': 'conn:abc/brief.pdf',
        'action': 'skip',
        'apply_to_rest': true,
      });
    });

    test('pause all, resume all and clear finished reach the engine', () async {
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({'jobs': const []}),
        'transfersClearFinished': (_) => okEnvelope({'removed': 2}),
      });
      final container = _container(engine);
      final queue = container.read(transferQueueProvider.notifier);
      await container.read(transferQueueProvider.future);

      await queue.pauseAll();
      await queue.resumeAll();
      final removed = await queue.clearFinished();

      expect(removed, 2);
      expect(engine.callsTo('transfersPauseAll'), hasLength(1));
      expect(engine.callsTo('transfersResumeAll'), hasLength(1));
    });

    test('phones start the queue while the app runs', () async {
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({'jobs': const []}),
      });
      final container = _container(engine);
      await container.read(transferQueueProvider.future);

      expect(engine.callsTo('transfersStart'), hasLength(1));
    });

    test('desktop leaves the queue to the background scheduler', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({'jobs': const []}),
      });
      final container = _container(engine);
      await container.read(transferQueueProvider.future);

      expect(engine.callsTo('transfersStart'), isEmpty);
    });
  });
}
