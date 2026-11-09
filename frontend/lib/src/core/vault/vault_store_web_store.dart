import 'vault_store.dart';
import 'vault_store_web.dart';

Future<VaultStore> openVaultStore() async => WebVaultStore();
