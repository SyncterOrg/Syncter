import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/domain/file_actions.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/transfer_job.dart';
import 'package:syncter/src/features/files/domain/transfer_labels.dart';
import 'package:syncter/src/features/files/presentation/files_errors.dart';

import 'files_test_support.dart';

FileLocation _place(String id, Map<String, bool> caps) =>
    FileLocation.fromJson(locationJson(id, capabilities: caps));

void main() {
  group('actions follow the place capabilities', () {
    test('a local folder offers everything, with Move to Trash', () {
      final local = _place('local:home', localCaps);

      expect(entryActions(local, isFolder: false), [
        FileAction.copyTo,
        FileAction.moveTo,
        FileAction.rename,
        FileAction.delete,
      ]);
      expect(entryActions(local, isFolder: true).first, FileAction.open);
      expect(
        actionLabel(
          FileAction.delete,
          style: deleteStyleFor(local.capabilities),
        ),
        'Move to Trash',
      );
    });

    test('a read-only storage offers only Copy to', () {
      final readOnly = _place('other:x/', readOnlyCaps);

      expect(entryActions(readOnly, isFolder: false), [FileAction.copyTo]);
      expect(allows(readOnly, FileAction.newFolder, isFolder: true), isFalse);
      expect(canWriteInto(readOnly), isFalse);
    });

    test('a storage without move does not offer Move to', () {
      final noMove = _place('conn:abc', {...plainS3Caps, 'move': false});

      expect(
        entryActions(noMove, isFolder: false),
        isNot(contains(FileAction.moveTo)),
      );
      expect(
        entryActions(noMove, isFolder: false),
        contains(FileAction.delete),
      );
    });

    test('New folder needs write on the folder itself', () {
      final s3 = _place('conn:abc', plainS3Caps);

      expect(allows(s3, FileAction.newFolder, isFolder: true), isTrue);
    });

    test('a copy needs read at the source and write at the destination', () {
      final local = _place('local:home', localCaps);
      final readOnly = _place('other:x/', readOnlyCaps);
      final s3 = _place('conn:abc', plainS3Caps);

      expect(canTransfer(move: false, source: local, dest: s3), isTrue);
      expect(canTransfer(move: false, source: readOnly, dest: local), isTrue);
      expect(canTransfer(move: false, source: local, dest: readOnly), isFalse);
    });

    test('a move also needs move and delete at the source', () {
      final local = _place('local:home', localCaps);
      final readOnly = _place('other:x/', readOnlyCaps);

      expect(canTransfer(move: true, source: local, dest: local), isTrue);
      expect(canTransfer(move: true, source: readOnly, dest: local), isFalse);
    });
  });

  group('delete wording follows the place', () {
    test('local files go to the system Trash', () {
      expect(
        deleteStyleFor(const LocationCapabilities(systemTrash: true)),
        DeleteStyle.systemTrash,
      );
    });

    test('a storage with its own trash keeps the item there', () {
      final drive = _place('conn:drive', driveCaps);

      expect(deleteStyleFor(drive.capabilities), DeleteStyle.ownTrash);
    });

    test('a versioned storage keeps old versions', () {
      final versioned = _place('conn:b2', {...plainS3Caps, 'versioning': true});

      expect(deleteStyleFor(versioned.capabilities), DeleteStyle.versioned);
    });

    test('a plain storage is delete forever', () {
      final s3 = _place('conn:abc', plainS3Caps);

      expect(deleteStyleFor(s3.capabilities), DeleteStyle.forever);
    });
  });

  test('Replace says when the old item is lost', () {
    TransferClash clash(Map<String, dynamic> said) => TransferClash.fromJson({
      ...clashJson()..remove('replace_loses_old'),
      ...said,
    });

    expect(clash({'replace_loses_old': false}).replaceLosesOld, isFalse);
    expect(clash({'replace_loses_old': true}).replaceLosesOld, isTrue);
    expect(clash({}).replaceLosesOld, isTrue, reason: 'the engine cannot tell');
    expect(replaceLabel(losesOld: false), 'Replace');
    expect(
      replaceLabel(losesOld: true),
      "Replace (the old one can't be recovered)",
    );
  });

  group('transfer jobs', () {
    test('parse state, kind, progress and the source name', () {
      final job = TransferJob.fromJson(
        jobJson(
          'job1',
          kind: 'move',
          state: 'running',
          source: 'local:home/Trip%20photos/IMG%201.jpg',
          bytesDone: 310,
          bytesTotal: 1000,
        ),
      );

      expect(job.kind, TransferKind.move);
      expect(job.state, TransferState.running);
      expect(job.sourceName, 'IMG 1.jpg');
      expect(job.fraction, closeTo(0.31, 1e-9));
    });

    test('progress falls back to files when bytes are unknown', () {
      final job = TransferJob.fromJson(
        jobJson('job1', itemsDone: 1, itemsTotal: 4),
      );

      expect(job.fraction, 0.25);
    });

    test('an unknown state reads as queued and needs_answer is active', () {
      expect(TransferState.fromWire('mystery'), TransferState.queued);
      expect(TransferState.needsAnswer.isActive, isTrue);
      expect(TransferState.done.isActive, isFalse);
    });

    test('counts make the Transfers header line', () {
      final jobs = [
        TransferJob.fromJson(jobJson('a', state: 'running')),
        TransferJob.fromJson(jobJson('b', state: 'queued')),
        TransferJob.fromJson(jobJson('c', state: 'paused')),
        TransferJob.fromJson(jobJson('d', state: 'paused')),
        TransferJob.fromJson(jobJson('e', state: 'failed')),
        TransferJob.fromJson(jobJson('f', state: 'done')),
      ];
      final counts = TransferCounts.of(jobs);

      expect(counts.headerLine, '1 running · 1 waiting · 2 paused · 1 failed');
      expect(counts.placeLine, '1 running');
    });

    test('no running job reads as nothing running', () {
      expect(const TransferCounts().headerLine, 'Nothing running');
      expect(const TransferCounts().placeLine, 'Nothing running');
    });

    test('status lines name the state and the destination', () {
      final running = TransferJob.fromJson(
        jobJson('a', bytesDone: 62, bytesTotal: 100),
      );
      final queued = TransferJob.fromJson(jobJson('b', state: 'queued'));
      final paused = TransferJob.fromJson(jobJson('c', state: 'paused'));
      final failed = TransferJob.fromJson(
        jobJson(
          'd',
          state: 'failed',
          errorMessage: "Home NAS can't be reached",
        ),
      );

      expect(
        transferStatusLine(running, to: 'Google Drive'),
        'To Google Drive · 62%',
      );
      expect(transferStatusLine(queued, to: 'Work S3'), 'To Work S3 · Waiting');
      expect(transferStatusLine(paused), 'Paused');
      expect(transferNotes(TransferJob.fromJson(jobJson('s'))), isEmpty);
      expect(
        transferNotes(
          TransferJob.fromJson({...jobJson('s'), 'skipped_items': 1}),
        ),
        ['1 item was skipped'],
      );
      expect(
        transferNotes(
          TransferJob.fromJson({...jobJson('s'), 'skipped_items': 4}),
        ),
        ['4 items were skipped'],
      );
      expect(transferStatusLine(failed), "Stopped · Home NAS can't be reached");
      expect(
        transferStatusLine(
          TransferJob.fromJson(
            jobJson(
              'r',
              kind: 'restore',
              state: 'failed',
              errorCode: 'INCOMPLETE_RESTORE',
              errorMessage: '2 files could not be restored; the rest is there',
            ),
          ),
        ),
        '2 files could not be restored; the rest is there',
      );
      expect(
        transferStatusLine(running, pausing: true, to: 'Work S3'),
        'To Work S3 · Finishing this file, then pausing',
      );
      expect(transferTitle(running), 'Copy “brief.pdf”');
    });
  });

  test('each engine error a person can meet has its own text', () {
    const codes = [
      'CAPABILITY_DENIED',
      'INVALID_INPUT',
      'INVALID_LOCATION',
      'IO_ERROR',
      'JOB_STATE',
      'LIST_ERROR',
      'NAME_EXISTS',
      'NOT_FOUND',
      'PLACE_REFUSED',
      'REPOSITORY_NOT_CONNECTED',
      'REPO_ERROR',
      'STORE_ERROR',
      'UNKNOWN_LOCATION',
      'VAULT_LOCKED',
    ];
    final unknown = filesErrorMessage(const LocationsException('OTHER', ''));
    for (final code in codes) {
      final text = filesErrorMessage(LocationsException(code, 'raw text'));
      expect(text, isNot(unknown), reason: code);
      expect(text, isNot(contains('raw text')), reason: code);
    }
  });
}
