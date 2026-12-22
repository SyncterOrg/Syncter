import 'dart:convert';

/// The engine's display allow list (`keystore.DisplayFields`). Only these
/// fields of a storage login may be kept in the app database.
const storageLoginDisplayKeys = <String>{
  'type',
  'account',
  'email',
  'user',
  'host',
  'port',
  'url',
  'endpoint',
  'region',
  'bucket',
  'path',
  'provider',
};

/// Key of the login token inside a stored connection or backup config. The
/// token names the login in the engine's key store; it is not a secret.
const storageLoginTokenKey = 'loginToken';

/// The login token in [stored], or null when the row holds no login (an old
/// row whose secrets were removed, or a row that was never registered).
String? storageLoginTokenOf(String? stored) {
  final decoded = _decodeMap(stored);
  final token = decoded?[storageLoginTokenKey];
  if (token is! String || token.trim().isEmpty) return null;
  return token.trim();
}

/// The non-secret fields of [stored], without the token.
Map<String, String> storageLoginDisplayOf(String? stored) {
  final decoded = _decodeMap(stored);
  if (decoded == null) return const {};
  return {
    for (final entry in decoded.entries)
      if (storageLoginDisplayKeys.contains(entry.key) && entry.value != null)
        entry.key: entry.value.toString(),
  };
}

/// The JSON a connection or backup row keeps for a login the engine holds:
/// the token and the display fields. Secrets never go in.
String storedLoginConfigJson({
  required String token,
  required Map<String, String> display,
}) {
  final kept = {
    for (final entry in display.entries)
      if (storageLoginDisplayKeys.contains(entry.key)) entry.key: entry.value,
    storageLoginTokenKey: token,
  };
  return jsonEncode(kept);
}

/// [stored] with every secret removed. Keeps the display fields and the token.
/// Safe to run on a row that is already clean.
String purgedStoredLoginConfig(String? stored) {
  final decoded = _decodeMap(stored);
  if (decoded == null) return '{}';
  final kept = <String, Object?>{};
  for (final entry in decoded.entries) {
    if (entry.value == null) continue;
    if (storageLoginDisplayKeys.contains(entry.key) ||
        entry.key == storageLoginTokenKey) {
      kept[entry.key] = entry.value;
    }
  }
  return jsonEncode(kept);
}

Map<String, Object?>? _decodeMap(String? raw) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) return null;
    return Map<String, Object?>.from(decoded);
  } on FormatException {
    return null;
  }
}
