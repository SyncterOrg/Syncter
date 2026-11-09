import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/data/sync_client_service.dart';
import 'recovery_api.dart';
import 'vault_sync_service.dart';

final recoveryApiProvider = Provider<RecoveryApi>((ref) {
  final sync = ref.watch(syncClientServiceProvider);
  return RecoveryApi(baseUrl: sync.serverUrl, tokenProvider: sync.getAuthToken);
});

final vaultSyncServiceProvider = Provider<VaultSyncService>((ref) {
  final sync = ref.watch(syncClientServiceProvider);
  return VaultSyncService(
    baseUrl: sync.serverUrl,
    tokenProvider: sync.getAuthToken,
  );
});
