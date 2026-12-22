// ignore_for_file: avoid_web_libraries_in_flutter

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show kDebugMode;

import '../platform/browser_upload_registry.dart';
import 'browser_uploads.dart';
import 'wasm_account_method.dart';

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
  ]) => _invokeWithin(wasmCallTimeout(method), method, payload);

  /// Calls one web method. A null [timeout] waits without a limit.
  static Future<Map<String, dynamic>> _invokeWithin(
    Duration? timeout,
    String method,
    Map<String, dynamic>? payload,
  ) async {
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
      final pending = api
          .call(method.toJS, (payload == null ? '' : jsonEncode(payload)).toJS)
          .toDart;
      final rawResult = timeout == null
          ? await pending
          : await pending.timeout(timeout);
      final decoded = jsonDecode(rawResult.toDart);
      return (decoded as Map).cast<String, dynamic>();
    } on TimeoutException {
      return {
        'success': false,
        'error':
            'Web FFI operation "$method" timed out after '
            '${timeout?.inSeconds ?? 0}s. Check the target endpoint and browser network access.',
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

  static Future<Map<String, dynamic>> prepareRepository(String backupId) {
    return _invoke('prepareRepository', {'backupId': backupId});
  }

  static Future<Map<String, dynamic>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String backupId,
  ) {
    return _invoke('getSnapshotSummariesBatch', {
      'snapshotIDs': snapshotIDs,
      'backupId': backupId,
    });
  }

  static final _uploads = BrowserUploads(
    stage: (files) => _invoke('stageBackupUploadSession', {'files': files}),
    release: releaseBrowserUploadSession,
  );

  static Future<Map<String, dynamic>> stageBackupUploadSession(
    List<Map<String, dynamic>> files,
  ) async {
    final result = await _uploads.stage(files);
    if (result['success'] == true) {
      final data = result['data'] as Map<String, dynamic>? ?? result;
      final sessionId = (data['session_id'] as String? ?? '').trim();
      if (sessionId.isNotEmpty) _uploads.remember(sessionId, files);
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
    String backupId,
  ) {
    return _invoke('getSnapshot', {
      'snapshotID': snapshotID,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> backup(Map<String, dynamic> request) {
    return _uploads.run(request, (request) => _invoke('backup', request));
  }

  static Future<Map<String, dynamic>> getBackupProgress() {
    return _invoke('getBackupProgress');
  }

  /// Presence check for `.gitignore` / `.stignore` / `.syncterignore` from
  /// the uploaded file list (`{"files": [...]}`).
  static Future<Map<String, dynamic>> detectIgnoreFiles(
    Map<String, dynamic> request,
  ) {
    return _invoke('detectIgnoreFiles', request);
  }

  static Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String backupId,
  ) async {
    return _unsupported('restores');
  }

  static Future<Map<String, dynamic>> restoreAdvanced({
    required String snapshotID,
    required String dest,
    required String backupId,
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
    List<String> includePaths = const [],
    String resumeFile = '',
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

  /// Bytes of a file on a connection, up to `max_bytes` (0 means the 1 GB
  /// cap). Stopped with [cancelOperation] and kind `local-copy`.
  static Future<Map<String, dynamic>> locationsReadFile(
    Map<String, dynamic> request,
  ) => _invoke('locationsReadFile', request);

  /// No scheduler lock in the browser; scheduling is a desktop concern.
  static Future<bool> holdSchedulerLock() async => true;

  static Future<Map<String, dynamic>> repositoryLayout() {
    return _invoke('repositoryLayout');
  }

  static Future<Map<String, dynamic>> upgradeRepositoryLayout({
    required String backupId,
  }) {
    return _invoke('upgradeRepositoryLayout', {
      'backupId': backupId,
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

  static Future<Map<String, dynamic>> check(String backupId) {
    return _invoke('check', {'backupId': backupId});
  }

  static Future<Map<String, dynamic>> prune(
    String backupId,
    String unusedPercent,
  ) {
    return _invoke('prune', {
      'backupId': backupId,
      'unusedPercent': unusedPercent,
    });
  }

  static Future<Map<String, dynamic>> pruneAdvanced({
    required String backupId,
    String unusedPercent = '5',
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) {
    return _invoke('pruneAdvanced', {
      'backupId': backupId,
      'unusedPercent': unusedPercent,
      'dryRun': dryRun,
      'repackCacheableOnly': repackCacheableOnly,
      'repackUncompressed': repackUncompressed,
      'maxRepackBytes': maxRepackBytes,
      'smallPackBytes': smallPackBytes,
    });
  }

  static Future<Map<String, dynamic>> listRepositoryKeys(
    String backupId,
  ) async {
    return _unsupported('repository keys');
  }

  static Future<Map<String, dynamic>> addRepositoryKey({
    required String backupId,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    return _unsupported('repository keys');
  }

  static Future<Map<String, dynamic>> removeRepositoryKey({
    required String backupId,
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
    required String backupId,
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
    required String backupId,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    return _unsupported('snapshot repair');
  }

  static Future<Map<String, dynamic>> repairRepositoryIndex({
    required String backupId,
    bool readAllPacks = false,
    bool confirm = false,
  }) async {
    return _unsupported('index repair');
  }

  static Future<Map<String, dynamic>> unlockRepository({
    required String backupId,
    bool removeAll = false,
    bool confirm = false,
  }) {
    return _invoke('unlockRepository', {
      'backupId': backupId,
      'remove_all': removeAll,
      'confirm': confirm,
    });
  }

  static Future<Map<String, dynamic>> copySnapshots({
    required String sourceRemote,
    required String sourcePath,
    required String sourceBackupId,
    required String destinationRemote,
    required String destinationPath,
    required String destinationBackupId,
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

  static Future<Map<String, dynamic>> resolveFolderSyncConflict(
    Map<String, dynamic> request,
  ) async => _unsupported('folder sync');

  static Future<Map<String, dynamic>?> folderSyncCryptRemote(
    Map<String, dynamic> request,
  ) async => _unsupported('folder sync');

  static Map<String, dynamic> loadFolderSyncReview(String stateDir) {
    throw UnsupportedError('Folder sync is not available in this runtime.');
  }

  /// The web build keeps its keys in memory; it has no engine vault.
  static Future<Map<String, dynamic>> vaultCall(
    String export,
    Map<String, dynamic> input,
  ) async {
    return {
      'success': false,
      'error': 'The vault is not available in the web build.',
      'code': 'UNSUPPORTED_PLATFORM',
    };
  }

  /// An account export on the web build. The engine's web twin has the same
  /// name with a lower-case first letter. `AccountDelete` has no limit: it can
  /// run for as long as the backups take to delete.
  static Future<Map<String, dynamic>> accountCall(
    String export,
    Map<String, dynamic> input,
  ) {
    return _invokeWithin(
      wasmAccountTimeout(export),
      wasmAccountMethod(export),
      input,
    );
  }

  static Future<Map<String, dynamic>> keyStoreConnectWithRecoveryKey({
    required String backupId,
    required String recoveryKey,
    required String remote,
    required String path,
  }) async {
    return {
      'success': false,
      'error': 'Recovery keys are not available in the web build.',
      'code': 'UNSUPPORTED_PLATFORM',
    };
  }

  static Future<Map<String, dynamic>> keyStoreConnectBackup(
    String backupId,
    String password,
  ) {
    return _invoke('keyStoreConnectBackup', {
      'backupId': backupId,
      'password': password,
    });
  }

  static Future<Map<String, dynamic>> keyStoreForgetLogin(String token) {
    return _invoke('keyStoreForgetLogin', {'token': token});
  }

  static Future<Map<String, dynamic>> registerRemote(
    String remoteName,
    Map<String, String> config, {
    String workspaceId = '',
  }) {
    return _invoke('keyStoreRegisterLogin', {
      'remoteName': remoteName,
      'config': config,
      if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
    });
  }

  static Future<Map<String, dynamic>> keyStoreLoginDisplay(String token) {
    return _invoke('keyStoreLoginDisplay', {'token': token});
  }

  static Future<Map<String, dynamic>> keyStoreLoginUpdate(
    String token,
    Map<String, String> changed,
  ) {
    return _invoke('keyStoreLoginUpdate', {'token': token, 'config': changed});
  }

  static Future<Map<String, dynamic>> keyStoreBackupSettingsPut(
    String backupId,
    Map<String, dynamic> settings,
  ) {
    return _invoke('keyStoreBackupSettingsPut', {
      'backupId': backupId,
      'settings': settings,
    });
  }

  static Future<Map<String, dynamic>> keyStoreBackupSettingsDelete(
    String backupId, {
    required bool forgetKey,
  }) {
    return _invoke('keyStoreBackupSettingsDelete', {
      'backupId': backupId,
      'forgetKey': forgetKey,
    });
  }

  static Future<Map<String, dynamic>> keyStoreBackupsList() {
    return _invoke('keyStoreBackupsList');
  }

  /// The web key store holds only this browser's backups; no other device's
  /// backup can open here.
  static Future<Map<String, dynamic>> keyStoreOpenBackup(String backupId) {
    return _invoke('keyStoreOpenBackup', {'backupId': backupId});
  }

  /// Re-registers a login the web key store holds (memory only).
  static Future<Map<String, dynamic>> registerRemoteByLogin(
    String remoteName, {
    String workspaceId = '',
  }) {
    return _invoke('rcloneRegisterRemoteByLogin', {
      'remoteName': remoteName,
      if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
    });
  }

  static Future<Map<String, dynamic>> initRepository(
    String remote,
    String path,
    String backupId,
  ) {
    return _invoke('initRepository', {
      'remote': remote,
      'path': path,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> listDir(
    String snapshotID,
    String browseDir,
    String backupId,
  ) {
    return _invoke('listDir', {
      'snapshotID': snapshotID,
      'browseDir': browseDir,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> extractFile(
    String snapshotID,
    String filePath,
    String backupId,
  ) {
    return _invoke('extractFile', {
      'snapshotID': snapshotID,
      'filePath': filePath,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) {
    return _invoke('diffSnapshots', {
      'snapshotId1': snapshotId1,
      'snapshotId2': snapshotId2,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> forgetSnapshots({
    required List<String> snapshotIds,
    required String backupId,
  }) {
    return _invoke('forgetSnapshots', {
      'snapshotIds': snapshotIds,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) {
    return _invoke('forgetByPolicy', {
      'backupId': backupId,
      'policy': policy,
      'groupBy': groupBy ?? {'host': true, 'path': true, 'tag': false},
      'dryRun': dryRun,
    });
  }

  static Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String backupId,
  }) {
    return _invoke('rewriteSnapshot', {
      'snapshotId': snapshotId,
      'excludePaths': excludePaths,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) {
    return _invoke('extractFileWithProgress', {
      'snapshotID': snapshotId,
      'filePath': filePath,
      'backupId': backupId,
      if (parentTreeId != null) 'parentTreeId': parentTreeId,
    });
  }

  static Future<Map<String, dynamic>> getExtractProgress() {
    return _invoke('getExtractProgress');
  }

  static Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String backupId,
    String? destPath,
  }) {
    return _invoke('extractSelection', {
      'snapshotID': snapshotId,
      'paths': paths,
      'backupId': backupId,
      if (destPath != null) 'destPath': destPath,
    });
  }

  static Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
  }) {
    return _invoke('extractSnapshotArchive', {
      'snapshotID': snapshotId,
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String backupId,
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
    required String backupId,
    required String directoryHandleToken,
    String? destPath,
  }) {
    return _invoke('restoreSnapshotToDirectory', {
      'snapshotID': snapshotId,
      'backupId': backupId,
      'directoryHandleToken': directoryHandleToken,
      if (destPath != null) 'destPath': destPath,
    });
  }

  static Future<Map<String, dynamic>> getRepoStats(String backupId) {
    return _invoke('getRepoStats', {'backupId': backupId});
  }

  static Future<Map<String, dynamic>> updateOptimizationSettings({
    required int browseCacheMemoryCapMB,
  }) {
    return _invoke('updateOptimizationSettings', {
      'browseCacheMemoryCapMB': browseCacheMemoryCapMB,
    });
  }
}
