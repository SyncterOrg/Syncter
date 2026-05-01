// ignore_for_file: avoid_web_libraries_in_flutter

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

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
  static const _browserUploadChunkSize = 512 * 1024;

  static Map<String, dynamic> _unsupported(String operation) {
    final message =
        'Restic operations are not available in the web build. Use the desktop or mobile app for $operation.';
    return {'success': false, 'error': message, 'code': _code};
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
          .toDart;
      final decoded = jsonDecode(rawResult.toDart);
      return (decoded as Map).cast<String, dynamic>();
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
    final usesBrowserTokens = files.any((file) {
      final token = (file['browserFileToken'] as String?)?.trim() ?? '';
      return token.isNotEmpty;
    });
    if (!usesBrowserTokens) {
      return _invoke('stageBackupUploadSession', {'files': files});
    }

    final hasInlineBytes = files.any((file) => file.containsKey('bytesBase64'));
    if (hasInlineBytes) {
      return {
        'success': false,
        'error':
            'Mixed browser upload payloads are not supported in the web build.',
        'code': 'INVALID_INPUT',
      };
    }

    final created = await _invoke('createBackupUploadSession');
    if (created['success'] != true) {
      return created;
    }
    final createdData = created['data'] as Map<String, dynamic>? ?? created;
    final sessionId = (createdData['session_id'] as String? ?? '').trim();
    if (sessionId.isEmpty) {
      return {
        'success': false,
        'error': 'The web upload session did not return an ID.',
        'code': 'UPLOAD_SESSION_ERROR',
      };
    }

    final pendingTokens = <String>{};
    try {
      for (final file in files) {
        final token = (file['browserFileToken'] as String? ?? '').trim();
        if (token.isEmpty) {
          return {
            'success': false,
            'error': 'Browser upload metadata is missing a file token.',
            'code': 'INVALID_INPUT',
          };
        }
        pendingTokens.add(token);

        final size = _parseInt(file['size']);
        var offset = 0;
        while (offset < size || (size == 0 && offset == 0)) {
          final chunkLength = size == 0
              ? 0
              : ((size - offset) < _browserUploadChunkSize
                    ? size - offset
                    : _browserUploadChunkSize);
          final chunk = await readBrowserUploadChunk(
            token,
            offset: offset,
            length: chunkLength,
          );
          if (size > 0 && chunk.isEmpty) {
            return {
              'success': false,
              'error':
                  'The browser stopped providing file data while uploading.',
              'code': 'UPLOAD_READ_ERROR',
            };
          }

          final appendResult = await _invoke('appendBackupUploadChunk', {
            'session_id': sessionId,
            'file_id': token,
            'name': file['name'],
            'relativePath': file['relativePath'],
            'size': size,
            if (file['modifiedAtMillis'] != null)
              'modifiedAtMillis': file['modifiedAtMillis'],
            'offset': offset,
            'bytesBase64': base64Encode(chunk),
            'finalChunk': size == 0 || (offset + chunk.lengthInBytes) >= size,
          });
          if (appendResult['success'] != true) {
            return appendResult;
          }

          if (size == 0) {
            break;
          }
          offset += chunk.lengthInBytes;
          if (offset >= size) {
            break;
          }
        }

        releaseBrowserUploadFiles(<String>[token]);
        pendingTokens.remove(token);
      }

      return _invoke('finishBackupUploadSession', {'session_id': sessionId});
    } catch (error) {
      await _invoke('discardBackupUploadSession', {'session_id': sessionId});
      return {
        'success': false,
        'error': 'Web FFI call failed: $error',
        'code': 'WASM_CALL_FAILED',
      };
    } finally {
      if (pendingTokens.isNotEmpty) {
        releaseBrowserUploadFiles(pendingTokens);
      }
    }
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
    return _invoke('backup', request);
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

  static Future<Map<String, dynamic>> disconnect() {
    return _invoke('disconnect');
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

  static int _parseInt(dynamic raw) {
    if (raw is int) {
      return raw;
    }
    if (raw is num) {
      return raw.toInt();
    }
    if (raw is String) {
      return int.tryParse(raw.trim()) ?? 0;
    }
    return 0;
  }
}
