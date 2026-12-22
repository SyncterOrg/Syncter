import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/data/backup_versions_service.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/name_index_service.dart';
import 'package:syncter/src/features/files/data/pins_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/backup_versions.dart';
import 'package:syncter/src/features/files/domain/transfer_job.dart';

/// Real answers of the engine, one file per call. The Go test
/// `TestFilesAnswersKeepTheirShape` keeps them equal to what the engine sends.
final _answers = Directory('../go/internal/engine/testdata/files_answers');

/// The engine call behind each method name that the services use.
const _calls = {
  'list': 'LocationsList',
  'connectionId': 'LocationsConnectionID',
  'resolve': 'LocationsResolve',
  'addLocal': 'LocationsAddLocal',
  'listStart': 'LocationsListStart',
  'listNext': 'LocationsListNext',
  'localCopy': 'LocationsLocalCopy',
  'backupToken': 'LocationsBackupToken',
  'liveItem': 'LocationsLiveItem',
  'newFolder': 'FilesNewFolder',
  'rename': 'FilesRename',
  'delete': 'FilesDelete',
  'versions': 'FilesVersions',
  'versionsProgress': 'FilesVersionsProgress',
  'pin': 'FilesPin',
  'unpin': 'FilesUnpin',
  'pins': 'FilesPins',
  'setPinLimit': 'FilesSetPinLimit',
  'search': 'FilesSearch',
  'indexRebuild': 'FilesIndexRebuild',
  'indexPlaces': 'FilesIndexPlaces',
  'transfersAdd': 'TransfersAdd',
  'transfersAddUpload': 'TransfersAddUpload',
  'transfersAddDownload': 'TransfersAddDownload',
  'transfersAddRestore': 'TransfersAddRestore',
  'transfersAddSync': 'TransfersAddSync',
  'transfersList': 'TransfersList',
  'transfersClearFinished': 'TransfersClearFinished',
};

Map<String, dynamic> _answer(String call) =>
    jsonDecode(File('${_answers.path}/$call.json').readAsStringSync())
        as Map<String, dynamic>;

/// Answers a service with what the engine really sent for that call.
Future<Map<String, dynamic>> _engine(String method, String payload) async =>
    _answer(_calls[method]!);

void main() {
  test('places and listings', () async {
    const service = LocationsService(_engine);

    final places = await service.list();
    final documents = places.firstWhere((p) => p.id == 'local:documents');
    expect(documents.kind, 'local');
    expect(documents.root, '/home/ada/Documents');
    expect(documents.capabilities.write, isTrue);
    final storage = places.firstWhere((p) => p.kind == 'conn');
    expect(storage.backend, 'webdav');
    expect(storage.capabilities.needsNetwork, isTrue);

    expect(await service.connectionId('any'), storage.id);
    expect((await service.resolve(storage.id)).backend, 'webdav');
    expect((await service.addLocal('/x')).root, '/home/ada/Picked');

    expect(await service.startListing(storage.id), isNotEmpty);
    final batch = await service.next('any');
    expect(batch.done, isTrue);
    final photo = batch.items.single;
    expect(photo.name, 'a.jpg');
    expect(photo.path, 'trip/a.jpg');
    expect(photo.isFolder, isFalse);
    expect(photo.size, 1);
    expect(photo.modified, isNotNull);
    expect((photo.pinned, photo.present), (true, true));

    final copy = await service.localCopy(id: 'any', requestId: 'r');
    expect(copy.path, endsWith('/report.txt'));
    expect(copy.size, 11);
  });

  test('actions', () async {
    const service = FileActionsService(_engine);
    final folder = await service.newFolder(parent: 'any', name: 'any');
    expect((folder.name, folder.isFolder), ('new', true));
    expect(folder.id, 'local:documents/new');
    expect((await service.rename(id: 'any', name: 'any')).name, 'old');
    await service.delete('any');
  });

  test('versions of a backup item', () async {
    const service = BackupVersionsService(_engine);
    expect(await service.backupToken('any'), hasLength(16));
    final live = await service.liveItem('any');
    expect(live!.id, 'local:documents/report.txt');
    expect(live.size, 3);
    final found = await service.versions(id: 'any', requestId: 'any');
    expect(found.unreadable, 0);
    final version = found.versions.single;
    expect(version.id, startsWith('snap:'));
    expect(version.id, contains(version.snapshot));
    expect(version.size, 3);
    expect(version.modified, isNotNull);
    expect((await service.progress()).active, isFalse);
  });

  test('items kept on this device', () async {
    const service = PinsService(_engine);
    final waiting = await service.pin('any');
    expect(waiting.id, isNotEmpty);
    expect(waiting.location, endsWith('/trip/a.jpg'));
    expect(waiting.state, 'pending');
    final kept = await service.list();
    expect(kept.pins.single.id, waiting.id);
    expect(kept.pins.single.state, 'pinned');
    expect(kept.usedBytes, 1);
    expect(kept.limitBytes, 5 << 30);
    expect(kept.freeBytes, greaterThan(0));
    await service.setLimit(0);
    await service.unpin('any');
  });

  test('the name index', () async {
    const service = NameIndexService(_engine);
    final place = (await service.places()).single;
    expect(place.place, startsWith('conn:'));
    expect(place.indexed, isTrue);
    expect(await service.rebuild('any', requestId: 'any'), 3);
    final hit = (await service.search('any')).single;
    expect((hit.name, hit.path), ('report.txt', 'report.txt'));
    expect(hit.place, place.place);

    final on = _answer('FilesIndexOn')['data'] as Map;
    expect((on['place'], on['indexed'], on['names']), (place.place, true, 3));
    final off = _answer('FilesIndexOff')['data'] as Map;
    expect((off['place'], off['indexed']), (place.place, false));
  });

  test('transfers', () async {
    const service = TransfersService(_engine);
    final copy = await service.add(
      kind: TransferKind.copy,
      source: 'any',
      dest: 'any',
    );
    expect(copy.kind, TransferKind.copy);
    expect(copy.state, TransferState.queued);
    expect(copy.source, endsWith('/report.txt'));
    expect(copy.dest, 'local:documents');
    final upload = await service.addUpload(paths: ['any'], dest: 'any');
    expect(upload.single.kind, TransferKind.upload);
    final download = await service.addDownload(sources: ['any'], folder: 'any');
    expect(download.single.kind, TransferKind.download);
    final restore = await service.addRestore(
      id: 'any',
      dest: 'any',
      choice: RestoreChoice.next,
    );
    expect(restore.kind, TransferKind.restore);
    final sync = await service.addSync(pair: 'any', dryRun: true);
    expect(sync.kind, TransferKind.sync);
    expect(sync.source, 'pair:pair-answers/a');

    final jobs = await service.list();
    final stopped = jobs.firstWhere((j) => j.clash != null);
    expect(stopped.state, TransferState.needsAnswer);
    expect(stopped.id, copy.id);
    expect(stopped.clash!.name, 'report.txt');
    expect(stopped.clash!.target, 'local:documents/report.txt');
    expect((stopped.clash!.sourceSize, stopped.clash!.targetSize), (11, 3));
    final others = jobs.where((j) => j != stopped);
    expect(others.map((j) => j.state).toSet(), {TransferState.done});
    expect(others.map((j) => j.kind), contains(TransferKind.pin));
    expect(await service.clearFinished(), others.length);
  });

  test('every stored answer is read by a test above', () {
    final stored = {
      for (final file in _answers.listSync())
        file.uri.pathSegments.last.replaceAll('.json', ''),
    };
    // On and Off are read as they are; Forget answers without data.
    const raw = {'FilesIndexOn', 'FilesIndexOff', 'FilesForget'};
    expect(stored, {..._calls.values, ...raw});
  });
}
