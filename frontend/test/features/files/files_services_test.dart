import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/file_actions.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/transfer_job.dart';

import 'files_test_support.dart';

void main() {
  group('LocationsService step 2 exports', () {
    test('addLocal sends the path and returns the new place', () async {
      final engine = FakeEngine({
        'addLocal': (_) => okEnvelope(
          locationJson('local:f0123456789ab', capabilities: localCaps),
        ),
      });
      final service = LocationsService(engine.invoke);

      final location = await service.addLocal('/Users/me/Projects');

      expect(location.id, 'local:f0123456789ab');
      expect(location.capabilities.systemTrash, isTrue);
      expect(jsonDecode(engine.callsTo('addLocal').single.payload), {
        'path': '/Users/me/Projects',
      });
    });

    test('removeLocal sends the ID and maps a refusal', () async {
      final engine = FakeEngine({
        'removeLocal': (_) => failEnvelope('UNKNOWN_LOCATION'),
      });
      final service = LocationsService(engine.invoke);

      await expectLater(
        service.removeLocal('local:f0123456789ab'),
        throwsA(
          isA<LocationsException>().having(
            (e) => e.code,
            'code',
            'UNKNOWN_LOCATION',
          ),
        ),
      );
      expect(jsonDecode(engine.callsTo('removeLocal').single.payload), {
        'id': 'local:f0123456789ab',
      });
    });

    test('resolve reads the capabilities of one Location', () async {
      final engine = FakeEngine({
        'resolve': (_) => okEnvelope({
          'id': 'conn:abc/',
          'kind': 'conn',
          'backend': 's3',
          'rel': '',
          'capabilities': plainS3Caps,
        }),
      });
      final service = LocationsService(engine.invoke);

      final location = await service.resolve('conn:abc/');

      expect(location.capabilities.deleteForever, isTrue);
      expect(location.capabilities.systemTrash, isFalse);
    });
  });

  group('FileActionsService', () {
    test('newFolder sends parent and name, returns the folder', () async {
      final engine = FakeEngine({
        'newFolder': (_) => okEnvelope({
          'id': 'conn:abc/Trip',
          'name': 'Trip',
          'path': 'Trip',
          'is_folder': true,
        }),
      });
      final service = FileActionsService(engine.invoke);

      final folder = await service.newFolder(parent: 'conn:abc/', name: 'Trip');

      expect(folder.isFolder, isTrue);
      expect(folder.id, 'conn:abc/Trip');
      expect(jsonDecode(engine.callsTo('newFolder').single.payload), {
        'parent': 'conn:abc/',
        'name': 'Trip',
      });
    });

    test('rename sends the ID and the new name', () async {
      final engine = FakeEngine({
        'rename': (_) => okEnvelope({
          'id': 'local:home/b.txt',
          'name': 'b.txt',
          'path': 'b.txt',
          'is_folder': false,
        }),
      });
      final service = FileActionsService(engine.invoke);

      final renamed = await service.rename(
        id: 'local:home/a.txt',
        name: 'b.txt',
      );

      expect(renamed.name, 'b.txt');
      expect(jsonDecode(engine.callsTo('rename').single.payload), {
        'id': 'local:home/a.txt',
        'name': 'b.txt',
      });
    });

    test('delete sends the ID; a clash with the trash is reported', () async {
      final engine = FakeEngine({
        'delete': (_) => failEnvelope('TRASH_FAILED'),
      });
      final service = FileActionsService(engine.invoke);

      await expectLater(
        service.delete('local:home/a.txt'),
        throwsA(isA<LocationsException>()),
      );
      expect(jsonDecode(engine.callsTo('delete').single.payload), {
        'id': 'local:home/a.txt',
      });
    });
  });

  group('TransfersService', () {
    test('add sends kind, source and destination', () async {
      final engine = FakeEngine({
        'transfersAdd': (_) => okEnvelope(jobJson('job1', kind: 'move')),
      });
      final service = TransfersService(engine.invoke);

      final job = await service.add(
        kind: TransferKind.move,
        source: 'local:home/a.txt',
        dest: 'conn:abc/',
      );

      expect(job.kind, TransferKind.move);
      expect(jsonDecode(engine.callsTo('transfersAdd').single.payload), {
        'kind': 'move',
        'source': 'local:home/a.txt',
        'dest': 'conn:abc/',
      });
    });

    test('list parses jobs, oldest first, with their states', () async {
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({
          'jobs': [
            jobJson('a', state: 'queued'),
            jobJson('b', state: 'needs_answer', clash: clashJson()),
          ],
        }),
      });
      final service = TransfersService(engine.invoke);

      final jobs = await service.list();

      expect(jobs.map((job) => job.state), [
        TransferState.queued,
        TransferState.needsAnswer,
      ]);
      expect(jobs.last.clash?.more, 6);
    });

    test('answer sends the action and apply_to_rest', () async {
      final engine = FakeEngine();
      final service = TransfersService(engine.invoke);

      await service.answer(
        id: 'job1',
        target: 'conn:abc/brief.pdf',
        action: ClashAnswer.keep,
        applyToRest: true,
      );

      expect(jsonDecode(engine.callsTo('transfersAnswer').single.payload), {
        'id': 'job1',
        'target': 'conn:abc/brief.pdf',
        'action': 'keep',
        'apply_to_rest': true,
      });
    });

    test('pause, resume, retry and cancel send the raw job ID', () async {
      final engine = FakeEngine();
      final service = TransfersService(engine.invoke);

      await service.pause('job1');
      await service.resume('job1');
      await service.retry('job1');
      await service.cancel('job1');

      expect(engine.calls.map((call) => call.method), [
        'transfersPause',
        'transfersResume',
        'transfersRetry',
        'transfersCancel',
      ]);
      expect(engine.calls.map((call) => call.payload).toSet(), {'job1'});
    });

    test('bulk actions and clear finished return the removed count', () async {
      final engine = FakeEngine({
        'transfersClearFinished': (_) => okEnvelope({'removed': 3}),
      });
      final service = TransfersService(engine.invoke);

      await service.pauseAll();
      await service.resumeAll();
      final removed = await service.clearFinished();
      await service.start();
      await service.stop();

      expect(removed, 3);
      expect(engine.calls.map((call) => call.method), [
        'transfersPauseAll',
        'transfersResumeAll',
        'transfersClearFinished',
        'transfersStart',
        'transfersStop',
      ]);
    });

    test('a failed envelope throws the engine code', () async {
      final engine = FakeEngine({
        'transfersPause': (_) => failEnvelope('JOB_STATE'),
      });
      final service = TransfersService(engine.invoke);

      await expectLater(
        service.pause('job1'),
        throwsA(
          isA<LocationsException>().having((e) => e.code, 'code', 'JOB_STATE'),
        ),
      );
    });
  });
}
