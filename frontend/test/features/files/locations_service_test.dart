import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';

import 'files_test_support.dart';

void main() {
  test('list parses locations and capabilities', () async {
    final service = LocationsService((method, payload) async {
      expect(method, 'list');
      return okEnvelope({
        'locations': [
          {
            'id': 'local:home/',
            'kind': 'local',
            'backend': 'local',
            'capabilities': {'read': true, 'write': true, 'system_trash': true},
          },
        ],
      });
    });

    final locations = await service.list();

    expect(locations.single.id, 'local:home/');
    expect(locations.single.capabilities.read, isTrue);
    expect(locations.single.capabilities.systemTrash, isTrue);
    expect(locations.single.capabilities.deleteForever, isFalse);
  });

  test('start listing sends the folder and refresh flag', () async {
    String? sentPayload;
    final service = LocationsService((method, payload) async {
      expect(method, 'listStart');
      sentPayload = payload;
      return okEnvelope({
        'listing_id': 'l0123456789abcdef',
        'listed_at': '2026-12-19T00:00:00Z',
        'cached': false,
      });
    });

    final id = await service.startListing('local:home/', refresh: true);

    expect(id, 'l0123456789abcdef');
    expect(jsonDecode(sentPayload!), {
      'id': 'local:home/',
      'recursive': false,
      'refresh': true,
    });
  });

  test('next maps items and the done flag', () async {
    final service = LocationsService(
      (_, _) async => okEnvelope({
        'items': [
          entryJson('notes.md', size: 2048, modified: '2026-12-18T10:00:00Z'),
        ],
        'done': true,
      }),
    );

    final batch = await service.next('l0123456789abcdef');

    expect(batch.done, isTrue);
    expect(batch.items.single.name, 'notes.md');
    expect(batch.items.single.size, 2048);
    expect(batch.items.single.modified, isNotNull);
  });

  test('a failed envelope throws the engine code', () async {
    final service = LocationsService((_, _) async => failEnvelope('NOT_FOUND'));

    expect(
      service.startListing('local:home/missing/'),
      throwsA(
        isA<LocationsException>().having((e) => e.code, 'code', 'NOT_FOUND'),
      ),
    );
  });

  test('connection ID reads the token from the envelope', () async {
    final service = LocationsService((_, payload) async {
      expect(jsonDecode(payload), {'remoteName': 'remote-1'});
      return okEnvelope({'id': 'conn:0123456789abcdef'});
    });

    expect(await service.connectionId('remote-1'), 'conn:0123456789abcdef');
  });
}
