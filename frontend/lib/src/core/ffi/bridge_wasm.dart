// ignore_for_file: avoid_web_libraries_in_flutter

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show kDebugMode;

import '../platform/browser_upload_registry.dart';

@JS('globalThis')
external JSObject get _globalThis;

@JS()
@staticInterop
class _SyncterWasm {}

extension _SyncterWasmExtension on _SyncterWasm {
  external JSPromise<JSString> call(JSString method, JSString payloadJson);
}

class FFIBridge {
  static const _code = 'UNSUPPORTED_PLATFORM';
  static const _invokeTimeout = Duration(seconds: 45);

  static Map<String, dynamic> _unsupported(String operation) {
    final message = 'Use the desktop or mobile app for $operation.';
    return {'success': false, 'error': message, 'code': _code};
  }

  static Future<Map<String, dynamic>> rcloneSync({
    required String sourcePath,
    required String destPath,
    bool deleteAtDest = true,
    bool copyEmptyDirs = false,
  }) async => _unsupported('folder sync');

  static Future<Map<String, dynamic>> rcloneCopy({
    required String sourcePath,
    required String destPath,
    bool copyEmptyDirs = false,
  }) async => _unsupported('folder sync');

  static Future<Map<String, dynamic>> rcloneBisync({
    required String path1,
    required String path2,
    String conflictResolve = 'newer',
    bool dryRun = false,
  }) async => _unsupported('two-way folder sync');

  static Future<Map<String, dynamic>> rcloneCheckRemote({
    required String sourcePath,
    required String destPath,
  }) async => _unsupported('folder sync checks');

  static Map<String, dynamic> rcloneGetSyncProgress() {
    return _unsupported('folder sync');
  }

  static Future<Map<String, dynamic>> _invoke(
    String method, [
    Map<String, dynamic>? payload,
  ]) async {
    final apiValue = _globalThis['syncterWasm'];
    if (apiValue == null) {
      return {
        'success': false,
        'error': 'Web FFI bootstrap is not available.',
        'code': 'WASM_BOOTSTRAP_MISSING',
      };
    }

    try {
      final api = apiValue as _SyncterWasm;
      final rawResult = await api
          .call(method.toJS, (payload == null ? '' : jsonEncode(payload)).toJS)
          .toDart
          .timeout(_invokeTimeout);
      final decoded = jsonDecode(rawResult.toDart);
      return (decoded as Map).cast<String, dynamic>();
    } on TimeoutException {
      return {
        'success': false,
        'error':
            'Web FFI operation "$method" timed out after '
            '${_invokeTimeout.inSeconds}s. Check the target endpoint and browser network access.',
        'code': 'WASM_TIMEOUT',
      };
    } catch (error) {
      return {
        'success': false,
        'error': 'Web FFI call failed: $error',
        'code': 'WASM_CALL_FAILED',
      };
    }
  }

  static Future<Map<String, dynamic>> connect(String remote, String path) {
    return _invoke('connect', {'remoteName': remote, 'path': path});
  }

  static Future<Map<String, dynamic>> listSnapshots() {
    return _invoke('listSnapshots');
  }

  static Future<Map<String, dynamic>> prepareRepository(String password) {
    return _invoke('prepareRepository', {'password': password});
  }

  static Future<Map<String, dynamic>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String password,
  ) {
    return _invoke('getSnapshotSummariesBatch', {
      'snapshotIDs': snapshotIDs,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> stageBackupUploadSession(
    List<Map<String, dynamic>> files,
  ) async {
    final result = await _invoke('stageBackupUploadSession', {'files': files});
    if (result['success'] == true) {
      final data = result['data'] as Map<String, dynamic>? ?? result;
      final sessionId = (data['session_id'] as String? ?? '').trim();
      final tokens = files
          .map((file) => (file['browserFileToken'] as String? ?? '').trim())
          .where((token) => token.isNotEmpty)
          .toSet()
          .toList(growable: false);
      if (sessionId.isNotEmpty && tokens.isNotEmpty) {
        pinBrowserUploadSession(sessionId, tokens);
      }
    }

    return result;
  }

  static Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String password,
  ) {
    return _invoke('getSnapshot', {
      'snapshotID': snapshotID,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> backup(Map<String, dynamic> request) {
    final sessionId = (request['browser_upload_session_id'] as String? ?? '')
        .trim();
    return _invoke('backup', request).whenComplete(() {
      if (sessionId.isNotEmpty) {
        releaseBrowserUploadSession(sessionId);
      }
    });
  }

  static Future<Map<String, dynamic>> getBackupProgress() {
    return _invoke('getBackupProgress');
  }

  static Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String password,
  ) async {
    return _unsupported('restores');
  }

  static Future<Map<String, dynamic>> restoreAdvanced({
    required String snapshotID,
    required String dest,
    required String password,
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  }) async {
    return _unsupported('advanced restores');
  }

  /// Browser builds have no disk for restic's cache; only logging applies.
  static Future<void> configure() async {
    await _invoke('configure', {'debugLogging': kDebugMode});
  }

  /// Stops a browser-upload backup; other backups do not run in the browser.
  static Future<Map<String, dynamic>> cancelBackup() =>
      cancelOperation('backup');

  /// Stops the running Wasm operations of [kind] ('' for all). Each call runs
  /// on its own goroutine, so this reaches one that is in progress.
  static Future<Map<String, dynamic>> cancelOperation(String kind) =>
      _invoke('cancelOperation', {'kind': kind});

  /// No scheduler lock in the browser; scheduling is a desktop concern.
  static Future<bool> holdSchedulerLock() async => true;

  static Future<Map<String, dynamic>> repositoryLayout() {
    return _invoke('repositoryLayout');
  }

  static Future<Map<String, dynamic>> upgradeRepositoryLayout({
    required String password,
  }) {
    return _invoke('upgradeRepositoryLayout', {
      'password': password,
      'confirm': true,
    });
  }

  /// The Wasm upgrade runs to completion inside one call; there is no
  /// separate progress to poll.
  static Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress() async {
    return {
      'success': true,
      'data': {'active': false, 'total': 0, 'moved': 0},
    };
  }

  static Future<Map<String, dynamic>> check(String password) {
    return _invoke('check', {'password': password});
  }

  static Future<Map<String, dynamic>> prune(
    String password,
    String unusedPercent,
  ) {
    return _invoke('prune', {
      'password': password,
      'unusedPercent': unusedPercent,
    });
  }

  static Future<Map<String, dynamic>> pruneAdvanced({
    required String password,
    String unusedPercent = '5',
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) {
    return _invoke('pruneAdvanced', {
      'password': password,
      'unusedPercent': unusedPercent,
      'dryRun': dryRun,
      'repackCacheableOnly': repackCacheableOnly,
      'repackUncompressed': repackUncompressed,
      'maxRepackBytes': maxRepackBytes,
      'smallPackBytes': smallPackBytes,
    });
  }

  static Future<Map<String, dynamic>> listRepositoryKeys(
    String password,
  ) async {
    return _unsupported('repository keys');
  }

  static Future<Map<String, dynamic>> addRepositoryKey({
    required String password,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    return _unsupported('repository keys');
  }

  static Future<Map<String, dynamic>> removeRepositoryKey({
    required String password,
    required String id,
  }) async {
    return _unsupported('repository keys');
  }

  static Future<Map<String, dynamic>> cancelCopy() async {
    return _unsupported('copy cancellation');
  }

  static Future<Map<String, dynamic>> copyProgress() async {
    return _unsupported('copy progress');
  }

  static Future<Map<String, dynamic>> checkAdvanced({
    required String password,
    bool readData = false,
  }) async {
    return _unsupported('deep repository checks');
  }

  static Future<Map<String, dynamic>> rclonePublicShareLink({
    required String remote,
    required String path,
    required String localPath,
    int expireSeconds = 604800,
  }) async {
    return _unsupported('rclone public links');
  }

  static Future<Map<String, dynamic>> startWebDav(String password) async {
    return _unsupported('WebDAV browsing');
  }

  static Future<Map<String, dynamic>> stopWebDav() async {
    return _unsupported('WebDAV browsing');
  }

  static Future<Map<String, dynamic>> repairSnapshots({
    required String password,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    return _unsupported('snapshot repair');
  }

  static Future<Map<String, dynamic>> repairRepositoryIndex({
    required String password,
    bool readAllPacks = false,
    bool confirm = false,
  }) async {
    return _unsupported('index repair');
  }

  static Future<Map<String, dynamic>> unlockRepository({
    required String password,
    bool removeAll = false,
    bool confirm = false,
  }) async {
    return _unsupported('repository unlock');
  }

  static Future<Map<String, dynamic>> copySnapshots({
    required String sourceRemote,
    required String sourcePath,
    required String sourcePassword,
    required String destinationRemote,
    required String destinationPath,
    required String destinationPassword,
    List<String> snapshotIds = const [],
    String host = '',
    String path = '',
    List<String> tags = const [],
  }) async {
    return _unsupported('snapshot copy');
  }

  static Future<Map<String, dynamic>> disconnect() {
    return _invoke('disconnect');
  }

  static Map<String, dynamic> startFolderSync(Map<String, dynamic> request) {
    throw UnsupportedError('Folder sync is not available in this runtime.');
  }

  static Map<String, dynamic> pollFolderSync(String runId) {
    throw UnsupportedError('Folder sync is not available in this runtime.');
  }

  static Map<String, dynamic> cancelFolderSync(String runId) {
    throw UnsupportedError('Folder sync is not available in this runtime.');
  }

  static Map<String, dynamic> resolveFolderSyncConflict(
    Map<String, dynamic> request,
  ) {
    throw UnsupportedError('Folder sync is not available in this runtime.');
  }

  static Future<Map<String, dynamic>> registerRemote(
    String remoteName,
    Map<String, String> config,
  ) {
    return _invoke('registerRemote', {
      'remoteName': remoteName,
      'config': config,
    });
  }

  static Future<Map<String, dynamic>> initRepository(
    String remote,
    String path,
    String password,
  ) {
    return _invoke('initRepository', {
      'remote': remote,
      'path': path,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) {
    return _invoke('listDir', {
      'snapshotID': snapshotID,
      'browseDir': browseDir,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> extractFile(
    String snapshotID,
    String filePath,
    String password,
  ) {
    return _invoke('extractFile', {
      'snapshotID': snapshotID,
      'filePath': filePath,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String password,
  }) {
    return _invoke('diffSnapshots', {
      'snapshotId1': snapshotId1,
      'snapshotId2': snapshotId2,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> forgetSnapshots({
    required List<String> snapshotIds,
    required String password,
  }) {
    return _invoke('forgetSnapshots', {
      'snapshotIds': snapshotIds,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) {
    return _invoke('forgetByPolicy', {
      'password': password,
      'policy': policy,
      'groupBy': groupBy ?? {'host': true, 'path': true, 'tag': false},
      'dryRun': dryRun,
    });
  }

  static Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String password,
  }) {
    return _invoke('rewriteSnapshot', {
      'snapshotId': snapshotId,
      'excludePaths': excludePaths,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String password,
    String? parentTreeId,
  }) {
    return _invoke('extractFileWithProgress', {
      'snapshotID': snapshotId,
      'filePath': filePath,
      'password': password,
      if (parentTreeId != null) 'parentTreeId': parentTreeId,
    });
  }

  static Future<Map<String, dynamic>> getExtractProgress() {
    return _invoke('getExtractProgress');
  }

  static Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String password,
    String? destPath,
  }) {
    return _invoke('extractSelection', {
      'snapshotID': snapshotId,
      'paths': paths,
      'password': password,
      if (destPath != null) 'destPath': destPath,
    });
  }

  static Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String password,
  }) {
    return _invoke('extractSnapshotArchive', {
      'snapshotID': snapshotId,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String password,
    required String outputPath,
  }) {
    return Future.value({
      'success': false,
      'error':
          'Native snapshot ZIP export is only available in the desktop app.',
      'code': 'UNSUPPORTED_PLATFORM',
    });
  }

  static Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String password,
    required String directoryHandleToken,
    String? destPath,
  }) {
    return _invoke('restoreSnapshotToDirectory', {
      'snapshotID': snapshotId,
      'password': password,
      'directoryHandleToken': directoryHandleToken,
      if (destPath != null) 'destPath': destPath,
    });
  }

  static Future<Map<String, dynamic>> getRepoStats(String password) {
    return _invoke('getRepoStats', {'password': password});
  }

  static Future<Map<String, dynamic>> updateOptimizationSettings({
    required int browseCacheMemoryCapMB,
  }) {
    return _invoke('updateOptimizationSettings', {
      'browseCacheMemoryCapMB': browseCacheMemoryCapMB,
    });
  }
}
