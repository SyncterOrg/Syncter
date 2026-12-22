import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/application/files_clock.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/folder_entries.dart';
import 'package:syncter/src/features/files/data/engine_call.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';

import 'files_test_support.dart';

const _folder = 'local:home';
const _listingId = 'l0123456789abcdef';

ProviderContainer _container(LocationsInvoker invoke) {
  final container = ProviderContainer(
    overrides: [
      filesClockProvider.overrideWithValue(
        () => DateTime.utc(2026, 12, 19, 0, 10),
      ),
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
      folderEntriesProvider('local:home/gone'),
      (_, _) {},
    );
    addTearDown(sub.close);

    await waitUntil(
      () => container.read(folderEntriesProvider('local:home/gone')).hasError,
    );

    final error = container
        .read(folderEntriesProvider('local:home/gone'))
        .error;
    expect(error, isA<LocationsException>());
    expect((error! as LocationsException).code, 'NOT_FOUND');
  });

  group("a list from the engine's memory", () {
    /// Lists 'old' from memory (read at [listedAt]); a fresh read gives
    /// [fresh].
    Future<(List<String>, int)> open({
      required String listedAt,
      required Map<String, dynamic> Function() fresh,
    }) async {
      var starts = 0;
      final container = _container((method, payload) async {
        if (method == 'listStart') {
          starts++;
          final refresh = jsonDecode(payload)['refresh'] == true;
          return okEnvelope({
            'listing_id': refresh ? 'fresh' : 'cached',
            'listed_at': listedAt,
            'cached': !refresh,
          });
        }
        if (method == 'listNext' && payload == 'fresh') return fresh();
        return okEnvelope({
          'items': [entryJson('old')],
          'done': true,
        });
      });
      final sub = container.listen(folderEntriesProvider(_folder), (_, _) {});
      addTearDown(sub.close);
      // Turns of the event loop, not a time: a busy computer needs longer.
      await pumpEventQueue();
      final entries = container.read(folderEntriesProvider(_folder));
      return (
        [for (final item in entries.requireValue.items) item.name],
        starts,
      );
    }

    test('is read again when it is not fresh', () async {
      final (names, _) = await open(
        listedAt: '2026-12-19T00:00:00Z',
        fresh: () => okEnvelope({
          'items': [entryJson('new')],
          'done': true,
        }),
      );
      expect(names, ['new']);
    });

    test('stays when it is fresh', () async {
      final (names, starts) = await open(
        listedAt: '2026-12-19T00:09:50Z',
        fresh: () => fail('no second read expected'),
      );
      expect(names, ['old']);
      expect(starts, 1);
    });

    test('stays on screen while the place cannot be reached', () async {
      final (names, starts) = await open(
        listedAt: '2026-12-19T00:00:00Z',
        fresh: () => failEnvelope('LIST_ERROR'),
      );
      expect(names, ['old']);
      expect(starts, 2);
    });

    test('is not replaced by only the items kept on this device', () async {
      final (names, starts) = await open(
        listedAt: '2026-12-19T00:00:00Z',
        fresh: () => okEnvelope({
          'items': [entryJson('kept')],
          'done': true,
          'offline': true,
        }),
      );
      expect(names, ['old']);
      expect(starts, 2);
    });
  });

  test('a rebuilt listing still takes its entries', () async {
    final container = _container((method, payload) async {
      if (method == 'listStart') return _started();
      return okEnvelope({
        'items': [entryJson('a')],
        'done': true,
      });
    });
    final sub = container.listen(folderEntriesProvider(_folder), (_, _) {});
    addTearDown(sub.close);
    await waitUntil(
      () => container.read(folderEntriesProvider(_folder)).value?.done == true,
    );

    container.invalidate(folderEntriesProvider(_folder));
    await container.read(folderEntriesProvider(_folder).future);

    await waitUntil(
      () =>
          container.read(folderEntriesProvider(_folder)).value?.items.length ==
          1,
    );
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
