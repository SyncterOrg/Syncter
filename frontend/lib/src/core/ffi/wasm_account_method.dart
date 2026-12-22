/// The web twin of an engine account export: the same name with a lower-case
/// first letter (`AccountStatus` is `accountStatus`).
String wasmAccountMethod(String export) {
  return '${export[0].toLowerCase()}${export.substring(1)}';
}

/// How long a web account call may run. `AccountDelete` deletes backups at
/// storage and can take longer than any limit, so it has none (null).
Duration? wasmAccountTimeout(String export) {
  if (export == 'AccountDelete') return null;
  return const Duration(minutes: 5);
}
