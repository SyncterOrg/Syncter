import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'bridge.dart';

part 'repository.g.dart';

// ── Typed FFI exception ───────────────────────────────────────────────────────
class FfiException implements Exception {
  final String message;
  final String? code;

  const FfiException(this.message, {this.code});

  @override
  String toString() => code != null ? '[$code] $message' : message;
}

void _require(Map<String, dynamic> result, String context) {
  if (result['success'] != true) {
    final msg = (result['error'] as String?)?.trim();
    final code = result['code'] as String?;
    throw FfiException(
      msg?.isNotEmpty == true ? msg! : '$context failed (unknown error)',
      code: code,
    );
  }
}

class FFIRepository {
  Future<void> connect(String remote, String path) async {
    final result = await FFIBridge.connect(remote, path);
    _require(result, 'connect');
  }

  Future<void> initRepository(
    String remote,
    String path,
    String password,
  ) async {
    final result = await FFIBridge.initRepository(remote, path, password);
    _require(result, 'initRepository');
  }

  Future<List<String>> listSnapshots() async {
    return FFIBridge.listSnapshots();
  }

  Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String password,
  ) async {
    final result = await FFIBridge.getSnapshot(snapshotID, password);
    _require(result, 'getSnapshot');
    return result;
  }

  /// Returns snapshot data: `{snapshot_id, size, files}`.
  /// Throws [FfiException] on any backend error so callers don't have to
  /// inspect the returned map — every failure path is surfaced.
  Future<Map<String, dynamic>> backup(String source, String password) async {
    final result = await FFIBridge.backup(source, password);
    _require(result, 'backup');
    return result['data'] as Map<String, dynamic>? ?? result;
  }

  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String password,
  ) async {
    final result = await FFIBridge.restore(snapshotID, dest, password);
    _require(result, 'restore');
    return result['data'] as Map<String, dynamic>? ?? result;
  }

  Future<Map<String, dynamic>> check(String password) async {
    final result = await FFIBridge.check(password);
    _require(result, 'check');
    return result['data'] as Map<String, dynamic>? ?? result;
  }

  Future<void> prune(String password, String unusedPercent) async {
    final result = await FFIBridge.prune(password, unusedPercent);
    _require(result, 'prune');
  }

  Future<void> disconnect() async {
    return FFIBridge.disconnect();
  }

  /// Registers a new rclone remote by writing [config] key-value pairs to the
  /// rclone config file on disk via the Go FFI export `RcloneRegisterRemote`.
  Future<void> registerRemote(
    String remoteName,
    Map<String, String> config,
  ) async {
    await FFIBridge.registerRemote(remoteName, config);
  }

  /// Lists entries in [browseDir] inside [snapshotID].
  /// Returns a list of `{name, type, size, mtime}` maps.
  Future<List<Map<String, dynamic>>> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async {
    final result = await FFIBridge.listDir(snapshotID, browseDir, password);
    _require(result, 'listDir');
    return List<Map<String, dynamic>>.from(result['data'] ?? []);
  }

  /// Extracts [filePath] from [snapshotID] to a temp location and returns the
  /// local filesystem path to the extracted file.
  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String password,
  ) async {
    final result =
        await FFIBridge.extractFile(snapshotID, filePath, password);
    _require(result, 'extractFile');
    return (result['data'] as Map<String, dynamic>)['local_path'] as String;
  }
}

@riverpod
FFIRepository ffiRepository(Ref ref) {
  return FFIRepository();
}
