import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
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

  EngineCloudFolders folders() => EngineCloudFolders(LocationsService(call));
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

  group('checking a new login', () {
    Map<String, dynamic> refused(String message) => {
      'success': false,
      'code': 'LISTING_FAILED',
      'error': message,
    };

    _FakeEngine answering(Map<String, dynamic> next) => _FakeEngine({
      'connectionId': _ok({'id': 'conn:abc'}),
      'listStart': _ok({'listing_id': 'L1'}),
      'listNext': next,
    });

    test('opens the storage once and ends the listing', () async {
      final engine = answering(
        _ok({
          'items': [_item('notes.txt', folder: false)],
          'done': false,
        }),
      );

      await engine.folders().checkAccess('c1');

      expect(engine.calls.map((call) => call.$1), [
        'connectionId',
        'listStart',
        'listNext',
        'listCancel',
      ]);
    });

    test('names the cause of a login that does not work', () async {
      final engine = answering(refused('ssh: unable to authenticate'));

      await expectLater(
        engine.folders().checkAccess('c1'),
        throwsA(
          isA<FfiException>().having(
            uiErrorMessage,
            'text',
            'The storage refused the sign-in. Check the user name, password or keys and try again.',
          ),
        ),
      );
    });

    test('accepts a key that may only open its own bucket', () async {
      final engine = answering(refused('AccessDenied: Access Denied'));

      await engine.folders().checkAccess('c1');
    });
  });
}
