import 'dart:convert';

import '../domain/location_models.dart';
import 'engine_call.dart';

/// The opt-in name index: searches the indexed places, and turns each place's
/// index on or off.
class NameIndexService {
  const NameIndexService(this._invoke);

  final LocationsInvoker _invoke;

  /// Names that match [query] in every indexed place. `INDEX_OFF` when no
  /// place is indexed.
  Future<List<SearchHit>> search(String query, {int limit = 100}) async {
    final data = await callEngine(
      _invoke,
      'search',
      jsonEncode({'query': query, 'limit': limit}),
    );
    return [
      for (final hit in data['results'] as List? ?? const [])
        SearchHit.fromJson(Map<String, dynamic>.from(hit as Map)),
    ];
  }

  Future<List<IndexedPlace>> places() async {
    final data = await callEngine(_invoke, 'indexPlaces', '');
    return [
      for (final place in data['places'] as List? ?? const [])
        IndexedPlace.fromJson(Map<String, dynamic>.from(place as Map)),
    ];
  }

  /// Turns the index on for a connection (`conn:<token>`) or a backup
  /// (`snap:<repoTok>`). The answer comes when every name is read; [cancel]
  /// with the same [requestId] stops it.
  Future<void> turnOn(String place, {required String requestId}) async {
    await callEngine(
      _invoke,
      'indexOn',
      jsonEncode({'id': place, 'request_id': requestId}),
    );
  }

  /// Turns the index of [place] off and removes its names.
  Future<void> turnOff(String place) async {
    await callEngine(_invoke, 'indexOff', jsonEncode({'id': place}));
  }

  /// Reads [place] again into the index. Returns how many names it holds.
  Future<int> rebuild(String place, {required String requestId}) async {
    final data = await callEngine(
      _invoke,
      'indexRebuild',
      jsonEncode({'id': place, 'request_id': requestId}),
    );
    return ((data['indexed'] ?? data['entries']) as num?)?.toInt() ?? 0;
  }

  /// Stops the read that was started with [requestId].
  Future<void> cancel(String requestId) async {
    await callEngine(_invoke, 'indexCancel', requestId);
  }
}
