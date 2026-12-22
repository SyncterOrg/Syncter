import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../connections/data/connection_service.dart';
import '../../folder_sync/data/sync_pair_service.dart';

part 'pair_storage_name.g.dart';

/// The connection name of a sync pair's storage side: the remote end of the
/// pair. Null when the pair or its storage is unknown.
@riverpod
Future<String?> pairStorageName(Ref ref, String pairId) async {
  final pairs = await ref.watch(syncPairServiceProvider).all();
  for (final pair in pairs) {
    if (pair.id != pairId) continue;
    for (final endpoint in [...pair.sources, ...pair.destinations]) {
      final connectionId = endpoint.connectionId;
      if (endpoint.kind != 'remote' || connectionId == null) continue;
      final connections = await ref
          .watch(connectionServiceProvider)
          .getAllConnections();
      for (final connection in connections) {
        if (connection.id == connectionId) return connection.displayName;
      }
      return null;
    }
  }
  return null;
}
