import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show kDebugMode, compute;
import 'package:path/path.dart' as p;

// ── Debug logger ─────────────────────────────────────────────────────────────
void _ffiLog(String message) {
  if (kDebugMode) {
    // ignore: avoid_print
    print('[FFI] $message');
  }
}

void _ffiLogCall(String fn, [Map<String, dynamic>? args]) {
  if (!kDebugMode) return;
  final argStr = args == null
      ? ''
      : args.entries.map((e) => '${e.key}=${e.value}').join(', ');
  _ffiLog('→ $fn($argStr)');
}

void _ffiLogResult(String fn, Map<String, dynamic> result, [Stopwatch? watch]) {
  if (!kDebugMode) return;
  final success = result['success'];
  final elapsed = watch == null ? '' : ' ${watch.elapsedMilliseconds}ms';
  if (success == true) {
    _ffiLog('← $fn OK$elapsed');
  } else {
    _ffiLog('← $fn FAILED$elapsed: ${result["error"] ?? result}');
  }
}

void _ffiLogError(String fn, Object e, StackTrace st, [Stopwatch? watch]) {
  if (!kDebugMode) return;
  final elapsed = watch == null ? '' : ' ${watch.elapsedMilliseconds}ms';
  _ffiLog('← $fn EXCEPTION$elapsed: $e\n$st');
}

// Helper to load the library
DynamicLibrary loadLibrary() {
  _ffiLog('Loading library on ${Platform.operatingSystem}…');
  try {
    if (Platform.isIOS) {
      _ffiLog('iOS: using DynamicLibrary.process()');
      return DynamicLibrary.process();
    }
    if (Platform.isAndroid) {
      _ffiLog('Android: opening librestic_ffi.so');
      return DynamicLibrary.open('librestic_ffi.so');
    }
    if (Platform.isMacOS) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      final candidates = [
        p.join(exeDir, 'librestic_ffi.dylib'),
        p.join(exeDir, '..', 'Frameworks', 'librestic_ffi.dylib'),
        p.join(exeDir, '..', '..', 'go', 'librestic_ffi.dylib'),
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) {
          _ffiLog('macOS: found at $path');
          return DynamicLibrary.open(path);
        }
      }
      return DynamicLibrary.open('librestic_ffi.dylib');
    }
    if (Platform.isWindows) {
      return DynamicLibrary.open('restic_ffi.dll');
    }
    if (Platform.isLinux) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      final candidates = [
        p.join(exeDir, 'lib', 'librestic_ffi.so'),
        p.join(exeDir, 'librestic_ffi.so'),
        p.join(exeDir, '..', '..', '..', '..', 'go', 'librestic_ffi.so'),
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) {
          _ffiLog('Linux: found at $path');
          return DynamicLibrary.open(path);
        }
      }
      return DynamicLibrary.open('librestic_ffi.so');
    }
    throw UnsupportedError('Unknown platform: ${Platform.operatingSystem}');
  } catch (e, st) {
    _ffiLog('FATAL: failed to load librestic_ffi — $e\n$st');
    rethrow;
  }
}

// C function signatures
typedef RcloneConnectFunc =
    Pointer<Utf8> Function(Pointer<Utf8> remote, Pointer<Utf8> path);
typedef RcloneConnect =
    Pointer<Utf8> Function(Pointer<Utf8> remote, Pointer<Utf8> path);

typedef RcloneListSnapshotsFunc = Pointer<Utf8> Function();
typedef RcloneListSnapshots = Pointer<Utf8> Function();

typedef RcloneGetSnapshotFunc =
    Pointer<Utf8> Function(Pointer<Utf8> snapshotID, Pointer<Utf8> password);
typedef RcloneGetSnapshot =
    Pointer<Utf8> Function(Pointer<Utf8> snapshotID, Pointer<Utf8> password);

typedef RcloneBackupFunc =
    Pointer<Utf8> Function(Pointer<Utf8> source, Pointer<Utf8> password);
typedef RcloneBackup =
    Pointer<Utf8> Function(Pointer<Utf8> source, Pointer<Utf8> password);

typedef RcloneBackupAdvancedFunc = Pointer<Utf8> Function(Pointer<Utf8> input);
typedef RcloneBackupAdvanced = Pointer<Utf8> Function(Pointer<Utf8> input);

typedef RcloneGetBackupProgressFunc = Pointer<Utf8> Function();
typedef RcloneGetBackupProgress = Pointer<Utf8> Function();

typedef RcloneRestoreFunc =
    Pointer<Utf8> Function(
      Pointer<Utf8> snapshotID,
      Pointer<Utf8> dest,
      Pointer<Utf8> password,
    );
typedef RcloneRestore =
    Pointer<Utf8> Function(
      Pointer<Utf8> snapshotID,
      Pointer<Utf8> dest,
      Pointer<Utf8> password,
    );

typedef RcloneInitFunc =
    Pointer<Utf8> Function(
      Pointer<Utf8> remote,
      Pointer<Utf8> path,
      Pointer<Utf8> password,
    );
typedef RcloneInit =
    Pointer<Utf8> Function(
      Pointer<Utf8> remote,
      Pointer<Utf8> path,
      Pointer<Utf8> password,
    );

typedef ResticCheckFunc = Pointer<Utf8> Function(Pointer<Utf8> password);
typedef ResticCheck = Pointer<Utf8> Function(Pointer<Utf8> password);

typedef ResticPruneFunc =
    Pointer<Utf8> Function(Pointer<Utf8> password, Pointer<Utf8> unusedPercent);
typedef ResticPrune =
    Pointer<Utf8> Function(Pointer<Utf8> password, Pointer<Utf8> unusedPercent);

typedef RcloneDisconnectFunc = Pointer<Utf8> Function();
typedef RcloneDisconnect = Pointer<Utf8> Function();

typedef RcloneRegisterRemoteFunc =
    Pointer<Utf8> Function(Pointer<Utf8> inputJSON);
typedef RcloneRegisterRemote = Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

typedef RcloneUpdateOptimizationSettingsFunc =
    Pointer<Utf8> Function(Pointer<Utf8> inputJSON);
typedef RcloneUpdateOptimizationSettings =
    Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

typedef RcloneICloudAuthFunc = Pointer<Utf8> Function(Pointer<Utf8> inputJSON);
typedef RcloneICloudAuth_N = Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

typedef RcloneICloudSubmit2FAFunc =
    Pointer<Utf8> Function(Pointer<Utf8> inputJSON);
typedef RcloneICloudSubmit2FA_N =
    Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

typedef RcloneListDirFunc =
    Pointer<Utf8> Function(
      Pointer<Utf8> snapshotID,
      Pointer<Utf8> browseDir,
      Pointer<Utf8> password,
    );
typedef RcloneListDir =
    Pointer<Utf8> Function(
      Pointer<Utf8> snapshotID,
      Pointer<Utf8> browseDir,
      Pointer<Utf8> password,
    );

typedef RcloneExtractFileFunc =
    Pointer<Utf8> Function(
      Pointer<Utf8> snapshotID,
      Pointer<Utf8> filePath,
      Pointer<Utf8> password,
    );
typedef RcloneExtractFile =
    Pointer<Utf8> Function(
      Pointer<Utf8> snapshotID,
      Pointer<Utf8> filePath,
      Pointer<Utf8> password,
    );

typedef RclonePrepareRepositoryFunc =
    Pointer<Utf8> Function(Pointer<Utf8> password);
typedef RclonePrepareRepository =
    Pointer<Utf8> Function(Pointer<Utf8> password);

typedef RcloneGetSnapshotSummariesBatchFunc =
    Pointer<Utf8> Function(Pointer<Utf8> inputJSON);
typedef RcloneGetSnapshotSummariesBatch =
    Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

Map<String, dynamic> _decodeJsonResponse(Pointer<Utf8> resultPtr) {
  return jsonDecode(resultPtr.toDartString()) as Map<String, dynamic>;
}

Map<String, dynamic> _runAdvancedBackupInBackground(String inputJson) {
  final lib = loadLibrary();
  final backup = lib
      .lookup<NativeFunction<RcloneBackupAdvancedFunc>>('RcloneBackupAdvanced')
      .asFunction<RcloneBackupAdvanced>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(backup(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runListDirInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final listDir = lib
      .lookup<NativeFunction<RcloneListDirFunc>>('RcloneListDir')
      .asFunction<RcloneListDir>();
  final idPtr = args['snapshotID']!.toNativeUtf8();
  final dirPtr = args['browseDir']!.toNativeUtf8();
  final pwdPtr = args['password']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(listDir(idPtr, dirPtr, pwdPtr));
  } finally {
    malloc.free(idPtr);
    malloc.free(dirPtr);
    malloc.free(pwdPtr);
  }
}

Map<String, dynamic> _runGetSnapshotSummariesBatchInBackground(
  String inputJson,
) {
  final lib = loadLibrary();
  final getSnapshotSummariesBatch = lib
      .lookup<NativeFunction<RcloneGetSnapshotSummariesBatchFunc>>(
        'RcloneGetSnapshotSummariesBatch',
      )
      .asFunction<RcloneGetSnapshotSummariesBatch>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(getSnapshotSummariesBatch(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

class FFIBridge {
  static final DynamicLibrary _lib = loadLibrary();

  // Lookup functions
  static final RcloneConnect _rcloneConnect = _lib
      .lookup<NativeFunction<RcloneConnectFunc>>('RcloneConnect')
      .asFunction<RcloneConnect>();

  static final RcloneListSnapshots _rcloneListSnapshots = _lib
      .lookup<NativeFunction<RcloneListSnapshotsFunc>>('RcloneListSnapshots')
      .asFunction<RcloneListSnapshots>();

  static final RcloneGetSnapshot _rcloneGetSnapshot = _lib
      .lookup<NativeFunction<RcloneGetSnapshotFunc>>('RcloneGetSnapshot')
      .asFunction<RcloneGetSnapshot>();

  static final RcloneGetBackupProgress _rcloneGetBackupProgress = _lib
      .lookup<NativeFunction<RcloneGetBackupProgressFunc>>(
        'RcloneGetBackupProgress',
      )
      .asFunction<RcloneGetBackupProgress>();

  static final RcloneRestore _rcloneRestore = _lib
      .lookup<NativeFunction<RcloneRestoreFunc>>('RcloneRestore')
      .asFunction<RcloneRestore>();

  static final RcloneInit _rcloneInit = _lib
      .lookup<NativeFunction<RcloneInitFunc>>('RcloneInit')
      .asFunction<RcloneInit>();

  static final ResticCheck _resticCheck = _lib
      .lookup<NativeFunction<ResticCheckFunc>>('ResticCheck')
      .asFunction<ResticCheck>();

  static final ResticPrune _resticPrune = _lib
      .lookup<NativeFunction<ResticPruneFunc>>('ResticPrune')
      .asFunction<ResticPrune>();

  static final RcloneDisconnect _rcloneDisconnect = _lib
      .lookup<NativeFunction<RcloneDisconnectFunc>>('RcloneDisconnect')
      .asFunction<RcloneDisconnect>();

  static final RcloneRegisterRemote _rcloneRegisterRemote = _lib
      .lookup<NativeFunction<RcloneRegisterRemoteFunc>>('RcloneRegisterRemote')
      .asFunction<RcloneRegisterRemote>();

  static final RcloneUpdateOptimizationSettings
  _rcloneUpdateOptimizationSettings = _lib
      .lookup<NativeFunction<RcloneUpdateOptimizationSettingsFunc>>(
        'RcloneUpdateOptimizationSettings',
      )
      .asFunction<RcloneUpdateOptimizationSettings>();

  static final RcloneICloudAuth_N _rcloneICloudAuth = _lib
      .lookup<NativeFunction<RcloneICloudAuthFunc>>('RcloneICloudAuth')
      .asFunction<RcloneICloudAuth_N>();

  static final RcloneICloudSubmit2FA_N _rcloneICloudSubmit2FA = _lib
      .lookup<NativeFunction<RcloneICloudSubmit2FAFunc>>(
        'RcloneICloudSubmit2FA',
      )
      .asFunction<RcloneICloudSubmit2FA_N>();

  static final RcloneExtractFile _rcloneExtractFile = _lib
      .lookup<NativeFunction<RcloneExtractFileFunc>>('RcloneExtractFile')
      .asFunction<RcloneExtractFile>();

  static final RclonePrepareRepository _rclonePrepareRepository = _lib
      .lookup<NativeFunction<RclonePrepareRepositoryFunc>>(
        'RclonePrepareRepository',
      )
      .asFunction<RclonePrepareRepository>();

  static Future<Map<String, dynamic>> connect(
    String remote,
    String path,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneConnect', {'remote': remote, 'path': path});
    final remotePtr = remote.toNativeUtf8();
    final pathPtr = path.toNativeUtf8();
    try {
      final resultPtr = _rcloneConnect(remotePtr, pathPtr);
      final jsonStr = resultPtr.toDartString();
      final result = jsonDecode(jsonStr) as Map<String, dynamic>;
      _ffiLogResult('RcloneConnect', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneConnect', e, st, stopwatch);
      rethrow;
    } finally {
      malloc.free(remotePtr);
      malloc.free(pathPtr);
    }
  }

  static Future<Map<String, dynamic>> listSnapshots() async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneListSnapshots');
    try {
      final resultPtr = _rcloneListSnapshots();
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneListSnapshots', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneListSnapshots', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> prepareRepository(String password) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RclonePrepareRepository', {'password': '***'});
    final pwdPtr = password.toNativeUtf8();
    try {
      final resultPtr = _rclonePrepareRepository(pwdPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RclonePrepareRepository', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RclonePrepareRepository', e, st, stopwatch);
      rethrow;
    } finally {
      malloc.free(pwdPtr);
    }
  }

  static Future<Map<String, dynamic>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneGetSnapshotSummariesBatch', {
      'snapshotCount': snapshotIDs.length,
      'password': '***',
    });
    final requestJson = jsonEncode({
      'snapshotIDs': snapshotIDs,
      'password': password,
    });
    try {
      final result = await compute(
        _runGetSnapshotSummariesBatchInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneGetSnapshotSummariesBatch', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneGetSnapshotSummariesBatch', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneGetSnapshot', {
      'snapshotID': snapshotID,
      'password': '***',
    });
    final idPtr = snapshotID.toNativeUtf8();
    final pwdPtr = password.toNativeUtf8();
    try {
      final resultPtr = _rcloneGetSnapshot(idPtr, pwdPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneGetSnapshot', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneGetSnapshot', e, st, stopwatch);
      rethrow;
    } finally {
      malloc.free(idPtr);
      malloc.free(pwdPtr);
    }
  }

  static Future<Map<String, dynamic>> backup(
    Map<String, dynamic> request,
  ) async {
    _ffiLogCall('RcloneBackup', request);
    final configJson = jsonEncode(request);
    return compute(_runAdvancedBackupInBackground, configJson);
  }

  static Future<Map<String, dynamic>> getBackupProgress() async {
    try {
      final resultPtr = _rcloneGetBackupProgress();
      return _decodeJsonResponse(resultPtr);
    } catch (e, st) {
      _ffiLogError('RcloneGetBackupProgress', e, st);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String password,
  ) async {
    _ffiLogCall('RcloneRestore', {
      'snapshotID': snapshotID,
      'dest': dest,
      'password': '***',
    });
    final idPtr = snapshotID.toNativeUtf8();
    final destPtr = dest.toNativeUtf8();
    final pwdPtr = password.toNativeUtf8();
    try {
      final resultPtr = _rcloneRestore(idPtr, destPtr, pwdPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneRestore', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRestore', e, st);
      rethrow;
    } finally {
      malloc.free(idPtr);
      malloc.free(destPtr);
      malloc.free(pwdPtr);
    }
  }

  static Future<Map<String, dynamic>> initRepository(
    String remote,
    String path,
    String password,
  ) async {
    _ffiLogCall('RcloneInit', {
      'remote': remote,
      'path': path,
      'password': '***',
    });
    final remotePtr = remote.toNativeUtf8();
    final pathPtr = path.toNativeUtf8();
    final pwdPtr = password.toNativeUtf8();
    try {
      final resultPtr = _rcloneInit(remotePtr, pathPtr, pwdPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneInit', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneInit', e, st);
      rethrow;
    } finally {
      malloc.free(remotePtr);
      malloc.free(pathPtr);
      malloc.free(pwdPtr);
    }
  }

  static Future<Map<String, dynamic>> check(String password) async {
    _ffiLogCall('ResticCheck', {'password': '***'});
    final pwdPtr = password.toNativeUtf8();
    try {
      final resultPtr = _resticCheck(pwdPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('ResticCheck', result);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticCheck', e, st);
      rethrow;
    } finally {
      malloc.free(pwdPtr);
    }
  }

  static Future<Map<String, dynamic>> prune(
    String password,
    String unusedPercent,
  ) async {
    _ffiLogCall('ResticPrune', {
      'password': '***',
      'unusedPercent': unusedPercent,
    });
    final pwdPtr = password.toNativeUtf8();
    final percentPtr = unusedPercent.toNativeUtf8();
    try {
      final resultPtr = _resticPrune(pwdPtr, percentPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('ResticPrune', result);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticPrune', e, st);
      rethrow;
    } finally {
      malloc.free(pwdPtr);
      malloc.free(percentPtr);
    }
  }

  static Future<Map<String, dynamic>> disconnect() async {
    _ffiLogCall('RcloneDisconnect');
    try {
      final resultPtr = _rcloneDisconnect();
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneDisconnect', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneDisconnect', e, st);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> registerRemote(
    String remoteName,
    Map<String, String> config,
  ) async {
    _ffiLogCall('RcloneRegisterRemote', {
      'remote': remoteName,
      'config': config,
    });
    final configJson = jsonEncode({'remoteName': remoteName, 'config': config});
    final configPtr = configJson.toNativeUtf8();
    try {
      final resultPtr = _rcloneRegisterRemote(configPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneRegisterRemote', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRegisterRemote', e, st);
      rethrow;
    } finally {
      malloc.free(configPtr);
    }
  }

  static Future<Map<String, dynamic>> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneListDir', {
      'snapshotID': snapshotID,
      'dir': browseDir,
      'password': '***',
    });
    final result = await compute(_runListDirInBackground, {
      'snapshotID': snapshotID,
      'browseDir': browseDir,
      'password': password,
    });
    _ffiLogResult('RcloneListDir', result, stopwatch);
    return result;
  }

  static Future<Map<String, dynamic>> extractFile(
    String snapshotID,
    String filePath,
    String password,
  ) async {
    _ffiLogCall('RcloneExtractFile', {
      'snapshotID': snapshotID,
      'file': filePath,
      'password': '***',
    });
    final idPtr = snapshotID.toNativeUtf8();
    final pathPtr = filePath.toNativeUtf8();
    final pwdPtr = password.toNativeUtf8();
    try {
      final resultPtr = _rcloneExtractFile(idPtr, pathPtr, pwdPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneExtractFile', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExtractFile', e, st);
      rethrow;
    } finally {
      malloc.free(idPtr);
      malloc.free(pathPtr);
      malloc.free(pwdPtr);
    }
  }

  static Future<Map<String, dynamic>> updateOptimizationSettings({
    required int browseCacheMemoryCapMB,
  }) async {
    final config = {'browseCacheMemoryCapMB': browseCacheMemoryCapMB};
    _ffiLogCall('RcloneUpdateOptimizationSettings', config);
    final configJson = jsonEncode(config);
    final configPtr = configJson.toNativeUtf8();
    try {
      final resultPtr = _rcloneUpdateOptimizationSettings(configPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneUpdateOptimizationSettings', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneUpdateOptimizationSettings', e, st);
      rethrow;
    } finally {
      malloc.free(configPtr);
    }
  }

  static Future<Map<String, dynamic>> iCloudAuth({
    required String remoteName,
    required String appleId,
    required String password,
  }) async {
    final input = {
      'remoteName': remoteName,
      'appleID': appleId,
      'password': password,
    };
    _ffiLogCall('RcloneICloudAuth', input);
    final inputPtr = jsonEncode(input).toNativeUtf8();
    try {
      final resultPtr = _rcloneICloudAuth(inputPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneICloudAuth', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneICloudAuth', e, st);
      rethrow;
    } finally {
      malloc.free(inputPtr);
    }
  }

  static Future<Map<String, dynamic>> iCloudSubmit2FA(String code) async {
    final input = {'code': code};
    _ffiLogCall('RcloneICloudSubmit2FA', input);
    final inputPtr = jsonEncode(input).toNativeUtf8();
    try {
      final resultPtr = _rcloneICloudSubmit2FA(inputPtr);
      final result = _decodeJsonResponse(resultPtr);
      _ffiLogResult('RcloneICloudSubmit2FA', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneICloudSubmit2FA', e, st);
      rethrow;
    } finally {
      malloc.free(inputPtr);
    }
  }
}
