import 'dart:async';

/// Zone value naming the repository of a native call (`{'remote', 'path'}`).
/// The repository transport sets it around long operations; the bridge
/// merges it into their JSON request, so the native side runs them on that
/// repository's own connection instead of the shared current one.
const repositoryTargetZoneKey = #syncterRepositoryTarget;

/// [request] plus the repository named by the current zone, if any.
Map<String, dynamic> withRepositoryTarget(Map<String, dynamic> request) {
  final target = Zone.current[repositoryTargetZoneKey];
  return target is Map<String, String> ? {...request, ...target} : request;
}
