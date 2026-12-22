import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sync_pair_service.dart';
import '../domain/sync_conflict.dart';
import '../domain/sync_pair.dart';

/// Every conflict of one pair, resolved or not.
final pairConflictsProvider = FutureProvider.autoDispose
    .family<List<SyncConflict>, String>(
      (ref, pairId) => ref.watch(syncPairServiceProvider).conflicts(pairId),
    );

class PairConflicts {
  const PairConflicts({required this.pair, required this.conflicts});

  final SyncPair pair;
  final List<SyncConflict> conflicts;
}

/// Pairs with unresolved conflicts, each with its unresolved conflicts.
final unresolvedConflictGroupsProvider =
    FutureProvider.autoDispose<List<PairConflicts>>((ref) async {
      final pairs = await ref.watch(syncPairServiceProvider).all();
      final groups = <PairConflicts>[];
      for (final pair in pairs) {
        final conflicts = (await ref.watch(
          pairConflictsProvider(pair.id).future,
        )).where((conflict) => conflict.resolution == 'unresolved').toList();
        if (conflicts.isNotEmpty) {
          groups.add(PairConflicts(pair: pair, conflicts: conflicts));
        }
      }
      return groups;
    });

/// Open folder sync conflicts across all pairs. Shown on Sync, Settings and the palette.
final totalSyncConflictCountProvider = FutureProvider.autoDispose<int>((
  ref,
) async {
  final groups = await ref.watch(unresolvedConflictGroupsProvider.future);
  return groups.fold<int>(0, (sum, group) => sum + group.conflicts.length);
});
