/// The web twin of an engine account export: the same name with a lower-case
/// first letter (`AccountStatus` is `accountStatus`).
String wasmAccountMethod(String export) {
  return '${export[0].toLowerCase()}${export.substring(1)}';
}

/// How long any other web call may run. Only connecting has a limit: the rest
/// has none (null), because the engine goes on after one, so work that is still
/// running would be reported as failed.
Duration? wasmCallTimeout(String method) =>
    method == 'connect' ? const Duration(seconds: 45) : null;

/// How long a web account call may run. `AccountDelete` deletes backups at
/// storage and can take longer than any limit, so it has none (null).
Duration? wasmAccountTimeout(String export) {
  if (export == 'AccountDelete') return null;
  return const Duration(minutes: 5);
}
