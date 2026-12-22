import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/setup/data/engine_cloud_folders.dart';

/// Stands in for the engine: answers each export from [replies] and records
/// the calls in order.
class _FakeEngine {
  _FakeEngine(this.replies);

  final Map<String, Map<String, dynamic>> replies;
  final calls = <(String, String)>[];

  Future<Map<String, dynamic>> call(String method, String payload) async {
    calls.add((method, payload));
    return replies[method] ?? {'success': true, 'data': <String, dynamic>{}};
  }

  EngineCloudFolders folders() =>
      EngineCloudFolders(LocationsService(call), FileActionsService(call));
}

Map<String, dynamic> _ok(Map<String, dynamic> data) => {
  'success': true,
  'exit_code': 0,
  'data': data,
};

Map<String, dynamic> _item(String name, {required bool folder}) => {
  'id': 'id-$name',
  'name': name,
  'path': name,
  'is_folder': folder,
  'size': 0,
};

void main() {
  test('lists the top folders of the login, sorted, files left out', () async {
    final engine = _FakeEngine({
      'connectionId': _ok({'id': 'conn:abc'}),
      'listStart': _ok({'listing_id': 'L1'}),
      'listNext': _ok({
        'items': [
          _item('Zeta', folder: true),
          _item('notes.txt', folder: false),
          _item('alpha', folder: true),
        ],
        'done': true,
      }),
    });

    final folders = await engine.folders().listFolders('c1');

    expect(folders.map((folder) => folder.name), ['alpha', 'Zeta']);
    expect(folders.first.path, 'alpha');
    expect(engine.calls.map((call) => call.$1), [
      'connectionId',
      'listStart',
      'listNext',
    ]);
    expect(jsonDecode(engine.calls[1].$2), containsPair('id', 'conn:abc'));
  });

  test('a listing that pages reads every page before it ends', () async {
    var page = 0;
    final engine = _FakeEngine({
      'connectionId': _ok({'id': 'conn:abc'}),
      'listStart': _ok({'listing_id': 'L1'}),
    });
    final folders = EngineCloudFolders(
      LocationsService((method, payload) async {
        if (method != 'listNext') return engine.call(method, payload);
        page++;
        return _ok({
          'items': [_item('folder$page', folder: true)],
          'done': page == 2,
        });
      }),
      FileActionsService(engine.call),
    );

    final listed = await folders.listFolders('c1');

    expect(listed.map((folder) => folder.name), ['folder1', 'folder2']);
  });

  test(
    'a failed listing throws the engine code and cancels the listing',
    () async {
      final engine = _FakeEngine({
        'connectionId': _ok({'id': 'conn:abc'}),
        'listStart': _ok({'listing_id': 'L1'}),
        'listNext': {
          'success': false,
          'code': 'REMOTE_AUTH_EXPIRED',
          'error': 'Sign in to this storage again.',
        },
      });

      await expectLater(
        engine.folders().listFolders('c1'),
        throwsA(
          isA<LocationsException>().having(
            (error) => error.code,
            'code',
            'REMOTE_AUTH_EXPIRED',
          ),
        ),
      );
      expect(engine.calls.last.$1, 'listCancel');
    },
  );

  test('creates a folder at the top of the login through the engine', () async {
    final engine = _FakeEngine({
      'connectionId': _ok({'id': 'conn:abc'}),
      'newFolder': _ok({
        'id': 'f9',
        'name': 'Photos',
        'path': 'Photos',
        'is_folder': true,
        'size': 0,
      }),
    });

    final created = await engine.folders().createFolder('c1', 'Photos');

    expect(created.name, 'Photos');
    expect(created.path, 'Photos');
    final newFolder = engine.calls.last;
    expect(newFolder.$1, 'newFolder');
    expect(jsonDecode(newFolder.$2), {'parent': 'conn:abc', 'name': 'Photos'});
  });

  test('a failed create throws the engine error', () async {
    final engine = _FakeEngine({
      'connectionId': _ok({'id': 'conn:abc'}),
      'newFolder': {
        'success': false,
        'code': 'FOLDER_EXISTS',
        'error': 'A folder with that name already exists.',
      },
    });

    await expectLater(
      engine.folders().createFolder('c1', 'Photos'),
      throwsA(
        isA<LocationsException>().having(
          (error) => error.code,
          'code',
          'FOLDER_EXISTS',
        ),
      ),
    );
  });
}
