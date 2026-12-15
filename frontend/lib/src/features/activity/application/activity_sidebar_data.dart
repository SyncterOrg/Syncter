import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../sync/data/sync_policy_service.dart';
import '../../sync/domain/sync_types.dart';

part 'activity_sidebar_data.g.dart';

/// The backup's sync policy, for the Activity sidebar's Backup settings rows.
@riverpod
Future<SyncPolicy> repositoryPolicy(Ref ref, String repositoryId) {
  return ref.watch(syncPolicyServiceProvider).getPolicy(repositoryId);
}
