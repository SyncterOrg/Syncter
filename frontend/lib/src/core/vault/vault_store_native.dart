import 'vault_store.dart';

Future<VaultStore> openVaultStore() => FileVaultStore.openDefault();
