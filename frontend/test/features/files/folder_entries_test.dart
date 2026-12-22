import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/folder_entries.dart';
import 'package:syncter/src/features/files/data/engine_call.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';

import 'files_test_support.dart';

const _folder = 'local:home/';
const _listingId = 'l0123456789abcdef';

ProviderContainer _container(LocationsInvoker invoke) {
  final container = ProviderContainer(
    overrides: [
      locationsServiceProvider.overrideWithValue(LocationsService(invoke)),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Map<String, dynamic> _started() => okEnvelope({
  'listing_id': _listingId,
  'listed_at': '2026-12-19T00:00:00Z',
  'cached': false,
});

void main() {
  test('appends batches in order until done', () async {
    final batches = [
      okEnvelope({
        'items': [entryJson('a')],
        'done': false,
      }),
      okEnvelope({'items': const [], 'done': false}),
      okEnvelope({
        'items': [entryJson('b')],
        'done': true,
      }),
    ];
    final container = _container((method, payload) async {
      if (method == 'listStart') return _started();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return batches.removeAt(0);
    });
    final sub = container.listen(folderEntriesProvider(_folder), (_, _) {});
    addTearDown(sub.close);

    await waitUntil(
      () => container.read(folderEntriesProvider(_folder)).value?.done == true,
    );

    final listing = container.read(folderEntriesProvider(_folder)).requireValue;
    expect(listing.items.map((item) => item.name), ['a', 'b']);
  });

  test('closing the listener cancels the running listing', () async {
    final cancelled = <String>[];
    final container = _container((method, payload) async {
      if (method == 'listStart') return _started();
      if (method == 'listCancel') {
        cancelled.add(payload);
        return okEnvelope();
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return okEnvelope({'items': const [], 'done': false});
    });
    final sub = container.listen(folderEntriesProvider(_folder), (_, _) {});

    await Future<void>.delayed(const Duration(milliseconds: 20));
    sub.close();

    await waitUntil(() => cancelled.isNotEmpty);
    expect(cancelled, [_listingId]);
  });

  test('a folder that is gone reports NOT_FOUND as an error state', () async {
    final container = _container((method, _) async {
      if (method == 'listStart') return failEnvelope('NOT_FOUND');
      return failEnvelope('LISTING_NOT_FOUND');
    });
    final sub = container.listen(
      folderEntriesProvider('local:home/gone/'),
      (_, _) {},
    );
    addTearDown(sub.close);

    await waitUntil(
      () => container.read(folderEntriesProvider('local:home/gone/')).hasError,
    );

    final error = container
        .read(folderEntriesProvider('local:home/gone/'))
        .error;
    expect(error, isA<LocationsException>());
    expect((error! as LocationsException).code, 'NOT_FOUND');
  });

  test('refresh starts a new listing with refresh true', () async {
    final startPayloads = <String>[];
    final container = _container((method, payload) async {
      if (method == 'listStart') {
        startPayloads.add(payload);
        return _started();
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return okEnvelope({'items': const [], 'done': true});
    });
    final sub = container.listen(folderEntriesProvider(_folder), (_, _) {});
    addTearDown(sub.close);
    await waitUntil(
      () => container.read(folderEntriesProvider(_folder)).value?.done == true,
    );

    await container.read(folderEntriesProvider(_folder).notifier).refresh();

    expect(startPayloads, hasLength(2));
    expect(jsonDecode(startPayloads.last)['refresh'], isTrue);
  });
}
