import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../sync/data/sync_policy_service.dart';
import '../../sync/domain/sync_types.dart';

/// The stored policy behind a location's backup plan (folders + frequency).
final backupPolicyProvider = FutureProvider.autoDispose
    .family<SyncPolicy, String>(
      (ref, repositoryId) =>
          ref.watch(syncPolicyServiceProvider).getPolicy(repositoryId),
    );
