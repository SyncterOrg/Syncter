import 'package:web/web.dart' as web;

import 'vault_models.dart';
import 'vault_store.dart';

/// Encrypted vault persisted in browser localStorage. The payload is already
/// password-encrypted; localStorage is only a durable byte store.
class WebVaultStore implements VaultStore {
  static const _key = 'syncter.vault.v1';

  @override
  Future<VaultRecord?> read() async {
    final raw = web.window.localStorage.getItem(_key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return VaultRecord.decode(raw);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(VaultRecord record) async {
    web.window.localStorage.setItem(_key, record.encode());
  }

  @override
  Future<void> delete() async {
    web.window.localStorage.removeItem(_key);
  }

  @override
  Future<T> locked<T>(Future<T> Function() body) => body();
}
