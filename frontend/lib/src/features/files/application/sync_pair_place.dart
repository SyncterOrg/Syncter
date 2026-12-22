import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../folder_sync/data/sync_pair_service.dart';
import '../../folder_sync/domain/sync_pair.dart';

part 'sync_pair_place.g.dart';

/// The sync pair behind a sync pair place, or null when it is gone.
@riverpod
Future<SyncPair?> syncPairPlace(Ref ref, String pairId) async {
  final pairs = await ref.watch(syncPairServiceProvider).all();
  for (final pair in pairs) {
    if (pair.id == pairId) return pair;
  }
  return null;
}

/// When the pair's latest run finished, or null when it has not finished.
@riverpod
Future<DateTime?> syncPairLastSynced(Ref ref, String pairId) async {
  final run = await ref.watch(syncPairServiceProvider).latestRun(pairId);
  return run?.finishedAt;
}
