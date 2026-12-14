import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart'
    show compute, debugPrint, kDebugMode, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'repository_target.dart';

// ── Debug logger ─────────────────────────────────────────────────────────────
void _ffiLog(String message) {
  if (kDebugMode) {
    debugPrint('[FFI] $message');
  }
}

final _secretKey = RegExp(
  r'password|secret|token|passphrase|key$',
  caseSensitive: false,
);

void _ffiLogCall(String fn, [Map<String, dynamic>? args]) {
  if (!kDebugMode) return;
  // Callers pass whole requests (a backup request carries the repository
  // password), so secrets are masked here rather than at each call site.
  final argStr = args == null
      ? ''
      : args.entries
            .map(
              (e) => '${e.key}=${_secretKey.hasMatch(e.key) ? '***' : e.value}',
            )
            .join(', ');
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
typedef RcloneConnectFunc = Pointer<Utf8> Function(
  Pointer<Utf8> remote,
  Pointer<Utf8> path,
);
typedef RcloneConnect = Pointer<Utf8> Function(
  Pointer<Utf8> remote,
  Pointer<Utf8> path,
);

typedef RcloneListSnapshotsFunc = Pointer<Utf8> Function();
typedef RcloneListSnapshots = Pointer<Utf8> Function();

typedef RcloneGetSnapshotFunc = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> password,
);
typedef RcloneGetSnapshot = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> password,
);

typedef RcloneBackupFunc = Pointer<Utf8> Function(
  Pointer<Utf8> source,
  Pointer<Utf8> password,
);
typedef RcloneBackup = Pointer<Utf8> Function(
  Pointer<Utf8> source,
  Pointer<Utf8> password,
);

typedef RcloneBackupAdvancedFunc = Pointer<Utf8> Function(Pointer<Utf8> input);
typedef RcloneBackupAdvanced = Pointer<Utf8> Function(Pointer<Utf8> input);

typedef RcloneGetBackupProgressFunc = Pointer<Utf8> Function();
typedef RcloneGetBackupProgress = Pointer<Utf8> Function();

typedef RcloneRestoreFunc = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> dest,
  Pointer<Utf8> password,
);
typedef RcloneRestore = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> dest,
  Pointer<Utf8> password,
);

typedef RcloneRestoreAdvancedFunc = Pointer<Utf8> Function(Pointer<Utf8> input);
typedef RcloneRestoreAdvanced = Pointer<Utf8> Function(Pointer<Utf8> input);

typedef RcloneInitFunc = Pointer<Utf8> Function(
  Pointer<Utf8> remote,
  Pointer<Utf8> path,
  Pointer<Utf8> password,
);
typedef RcloneInit = Pointer<Utf8> Function(
  Pointer<Utf8> remote,
  Pointer<Utf8> path,
  Pointer<Utf8> password,
);

typedef ResticCheckFunc = Pointer<Utf8> Function(Pointer<Utf8> password);
typedef ResticCheck = Pointer<Utf8> Function(Pointer<Utf8> password);

typedef ResticPruneFunc = Pointer<Utf8> Function(
  Pointer<Utf8> password,
  Pointer<Utf8> unusedPercent,
);
typedef ResticPrune = Pointer<Utf8> Function(
  Pointer<Utf8> password,
  Pointer<Utf8> unusedPercent,
);

typedef ResticPruneAdvancedFunc = Pointer<Utf8> Function(Pointer<Utf8> input);
typedef ResticPruneAdvanced = Pointer<Utf8> Function(Pointer<Utf8> input);

typedef RcloneDisconnectFunc = Pointer<Utf8> Function();
typedef RcloneDisconnect = Pointer<Utf8> Function();

typedef RcloneRegisterRemoteFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneRegisterRemote = Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

typedef RcloneUpdateOptimizationSettingsFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneUpdateOptimizationSettings = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneListDirFunc = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> browseDir,
  Pointer<Utf8> password,
);
typedef RcloneListDir = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> browseDir,
  Pointer<Utf8> password,
);

typedef RcloneExtractFileFunc = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> filePath,
  Pointer<Utf8> password,
);
typedef RcloneExtractFile = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> filePath,
  Pointer<Utf8> password,
);

typedef RclonePrepareRepositoryFunc = Pointer<Utf8> Function(
  Pointer<Utf8> password,
);
typedef RclonePrepareRepository = Pointer<Utf8> Function(
  Pointer<Utf8> password,
);

typedef RcloneGetSnapshotSummariesBatchFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneGetSnapshotSummariesBatch = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneGetRepoStatsFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneGetRepoStats = Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

// --- New FFI exports: diff, forget, rewrite, extract ---
typedef RcloneDiffSnapshotsFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneDiffSnapshots = Pointer<Utf8> Function(Pointer<Utf8> inputJSON);

typedef RcloneForgetSnapshotsFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneForgetSnapshotsDart = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneForgetByPolicyFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneForgetByPolicyDart = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneRewriteSnapshotFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneRewriteSnapshotDart = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneExtractFileWithProgressFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneExtractFileWithProgressDart = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneGetExtractProgressFunc = Pointer<Utf8> Function();
typedef RcloneGetExtractProgressDart = Pointer<Utf8> Function();

typedef RcloneExtractSelectionFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneExtractSelectionDart = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneExportSnapshotArchiveFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneExportSnapshotArchiveDart = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef _FreeCStringNative = Void Function(Pointer<Utf8>);
typedef _FreeCString = void Function(Pointer<Utf8>);

// Resolved lazily per isolate (compute() isolates have their own globals).
_FreeCString? _freeCString;
bool _freeCStringResolved = false;

/// Releases a response string returned by the Go FFI. Every exported function
/// returns a `C.CString` (C heap); without this each call leaked its JSON
/// response. The string must be freed by Go's allocator, not `malloc.free`.
/// A native library built before `FreeCString` existed keeps the old (leaky)
/// behaviour instead of failing.
void _releaseFfiString(Pointer<Utf8> ptr) {
  if (ptr == nullptr) return;
  if (!_freeCStringResolved) {
    _freeCStringResolved = true;
    try {
      _freeCString = loadLibrary()
          .lookup<NativeFunction<_FreeCStringNative>>('FreeCString')
          .asFunction<_FreeCString>();
    } on ArgumentError {
      _freeCString = null;
    }
  }
  _freeCString?.call(ptr);
}

Map<String, dynamic> _decodeJsonResponse(Pointer<Utf8> resultPtr) {
  try {
    return jsonDecode(resultPtr.toDartString()) as Map<String, dynamic>;
  } finally {
    _releaseFfiString(resultPtr);
  }
}

Map<String, dynamic> _runAdvancedBackupInBackground(String inputJson) {
  final lib = loadLibrary();
  final backup = lib
      .lookup<NativeFunction<RcloneBackupAdvancedFunc>>('RcloneBackupAdvanced')
      .asFunction<RcloneBackupAdvanced>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    final response = _decodeJsonResponse(backup(inputPtr));
    final data = response['data'];
    if (data is Map<String, dynamic>) {
      encodeTreeByPathForStorage(data);
    }
    return response;
  } finally {
    malloc.free(inputPtr);
  }
}

/// Replaces `tree_by_path` (path → {tree_id, entries}) with
/// `tree_by_path_json` (path → [tree_id, entries JSON]), encoding each
/// distinct tree once. Run inside the background isolate so the UI isolate
/// receives plain strings instead of converting and re-encoding a possibly
/// huge directory map after every backup.
@visibleForTesting
void encodeTreeByPathForStorage(Map<String, dynamic> data) {
  final raw = data.remove('tree_by_path');
  if (raw is! Map) return;
  // Native backups send each tree's entries once and leave them out (null)
  // for trees the app already stores; those get an empty payload here.
  final encodedByTree = <String, String>{};
  for (final directory in raw.values) {
    if (directory is! Map || directory['entries'] == null) continue;
    final treeId = (directory['tree_id'] as String?)?.trim() ?? '';
    if (treeId.isEmpty) continue;
    encodedByTree.putIfAbsent(treeId, () => jsonEncode(directory['entries']));
  }
  final out = <String, List<String>>{};
  for (final entry in raw.entries) {
    final path = entry.key;
    final directory = entry.value;
    if (path is! String || directory is! Map) continue;
    final treeId = (directory['tree_id'] as String?)?.trim() ?? '';
    if (treeId.isEmpty) continue;
    out[path] = [treeId, encodedByTree[treeId] ?? ''];
  }
  data['tree_by_path_json'] = out;
}

Map<String, dynamic> _runRestoreInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final restore = lib
      .lookup<NativeFunction<RcloneRestoreFunc>>('RcloneRestore')
      .asFunction<RcloneRestore>();
  final idPtr = args['snapshotID']!.toNativeUtf8();
  final destPtr = args['dest']!.toNativeUtf8();
  final pwdPtr = args['password']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(restore(idPtr, destPtr, pwdPtr));
  } finally {
    malloc.free(idPtr);
    malloc.free(destPtr);
    malloc.free(pwdPtr);
  }
}

Map<String, dynamic> _runRestoreAdvancedInBackground(String inputJson) {
  final lib = loadLibrary();
  final restore = lib
      .lookup<NativeFunction<RcloneRestoreAdvancedFunc>>(
        'RcloneRestoreAdvanced',
      )
      .asFunction<RcloneRestoreAdvanced>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(restore(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runCheckInBackground(String password) {
  final lib = loadLibrary();
  final check = lib
      .lookup<NativeFunction<ResticCheckFunc>>('ResticCheck')
      .asFunction<ResticCheck>();
  final pwdPtr = password.toNativeUtf8();
  try {
    return _decodeJsonResponse(check(pwdPtr));
  } finally {
    malloc.free(pwdPtr);
  }
}

Map<String, dynamic> _runPruneAdvancedInBackground(String inputJson) {
  final lib = loadLibrary();
  final prune = lib
      .lookup<NativeFunction<ResticPruneAdvancedFunc>>('ResticPruneAdvanced')
      .asFunction<ResticPruneAdvanced>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(prune(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runPruneInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final prune = lib
      .lookup<NativeFunction<ResticPruneFunc>>('ResticPrune')
      .asFunction<ResticPrune>();
  final pwdPtr = args['password']!.toNativeUtf8();
  final percentPtr = args['unusedPercent']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(prune(pwdPtr, percentPtr));
  } finally {
    malloc.free(pwdPtr);
    malloc.free(percentPtr);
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

Map<String, dynamic> _runExtractFileInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final extractFile = lib
      .lookup<NativeFunction<RcloneExtractFileFunc>>('RcloneExtractFile')
      .asFunction<RcloneExtractFile>();
  final idPtr = args['snapshotID']!.toNativeUtf8();
  final pathPtr = args['filePath']!.toNativeUtf8();
  final pwdPtr = args['password']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(extractFile(idPtr, pathPtr, pwdPtr));
  } finally {
    malloc.free(idPtr);
    malloc.free(pathPtr);
    malloc.free(pwdPtr);
  }
}

Map<String, dynamic> _runGetRepoStatsInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneGetRepoStatsFunc>>('RcloneGetRepoStats')
      .asFunction<RcloneGetRepoStats>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runPrepareRepositoryInBackground(String password) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RclonePrepareRepositoryFunc>>(
        'RclonePrepareRepository',
      )
      .asFunction<RclonePrepareRepository>();
  final pwdPtr = password.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(pwdPtr));
  } finally {
    malloc.free(pwdPtr);
  }
}

// --- Background isolate runners for new FFI exports ---

Map<String, dynamic> _runDiffSnapshotsInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneDiffSnapshotsFunc>>('RcloneDiffSnapshots')
      .asFunction<RcloneDiffSnapshots>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runForgetSnapshotsInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneForgetSnapshotsFunc>>(
        'RcloneForgetSnapshots',
      )
      .asFunction<RcloneForgetSnapshotsDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runForgetByPolicyInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneForgetByPolicyFunc>>('RcloneForgetByPolicy')
      .asFunction<RcloneForgetByPolicyDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runRewriteSnapshotInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneRewriteSnapshotFunc>>(
        'RcloneRewriteSnapshot',
      )
      .asFunction<RcloneRewriteSnapshotDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runExtractFileWithProgressInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneExtractFileWithProgressFunc>>(
        'RcloneExtractFileWithProgress',
      )
      .asFunction<RcloneExtractFileWithProgressDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runExtractSelectionInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneExtractSelectionFunc>>(
        'RcloneExtractSelection',
      )
      .asFunction<RcloneExtractSelectionDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runExportSnapshotArchiveInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneExportSnapshotArchiveFunc>>(
        'RcloneExportSnapshotArchive',
      )
      .asFunction<RcloneExportSnapshotArchiveDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

Map<String, dynamic> _runCancelCopyInBackground(String _) {
  final lib = loadLibrary();
  final cancel = lib
      .lookup<NativeFunction<Pointer<Utf8> Function()>>('ResticCopyCancel')
      .asFunction<Pointer<Utf8> Function()>();
  return _decodeJsonResponse(cancel());
}

Map<String, dynamic> _runCopyProgressInBackground(String _) {
  final lib = loadLibrary();
  final progress = lib
      .lookup<NativeFunction<Pointer<Utf8> Function()>>('ResticCopyProgress')
      .asFunction<Pointer<Utf8> Function()>();
  return _decodeJsonResponse(progress());
}

Map<String, dynamic> _runNoArgFunction(String functionName) {
  final fn = loadLibrary()
      .lookup<NativeFunction<Pointer<Utf8> Function()>>(functionName)
      .asFunction<Pointer<Utf8> Function()>();
  return _decodeJsonResponse(fn());
}

/// Runs an export that takes C strings ([call] is the name, then the
/// arguments) in a background isolate. Exports that may wait on the network
/// or burn CPU (connecting, listing, key derivation) must never run on the UI
/// isolate: the app cannot draw a frame until they return.
Map<String, dynamic> _runStringFunctionInBackground(List<String> call) {
  final lib = loadLibrary();
  final name = call.first;
  final args = [for (final arg in call.skip(1)) arg.toNativeUtf8()];
  try {
    final Pointer<Utf8> result = switch (args.length) {
      0 =>
        lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
          name,
        )(),
      1 =>
        lib.lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Utf8>)
        >(name)(args[0]),
      2 =>
        lib.lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)
        >(name)(args[0], args[1]),
      3 =>
        lib.lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>)
        >(name)(args[0], args[1], args[2]),
      _ => throw ArgumentError.value(call.length, 'call', 'up to 3 arguments'),
    };
    return _decodeJsonResponse(result);
  } finally {
    for (final arg in args) {
      malloc.free(arg);
    }
  }
}

Map<String, dynamic> _runJsonFunctionInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final functionName = args['function']!;
  final inputJson = args['input']!;
  final fn = lib
      .lookup<NativeFunction<Pointer<Utf8> Function(Pointer<Utf8>)>>(
        functionName,
      )
      .asFunction<Pointer<Utf8> Function(Pointer<Utf8>)>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    malloc.free(inputPtr);
  }
}

class FFIBridge {
  static final DynamicLibrary _lib = loadLibrary();

  // Lookup functions
  static final RcloneGetBackupProgress _rcloneCancelBackup = _lib
      .lookup<NativeFunction<RcloneGetBackupProgressFunc>>('RcloneCancelBackup')
      .asFunction<RcloneGetBackupProgress>();
  static final RcloneGetBackupProgress _rcloneGetBackupProgress = _lib
      .lookup<NativeFunction<RcloneGetBackupProgressFunc>>(
        'RcloneGetBackupProgress',
      )
      .asFunction<RcloneGetBackupProgress>();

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

  // Lookup for getExtractProgress (lightweight, direct call)
  static final RcloneGetExtractProgressDart _rcloneGetExtractProgress = _lib
      .lookup<NativeFunction<RcloneGetExtractProgressFunc>>(
        'RcloneGetExtractProgress',
      )
      .asFunction<RcloneGetExtractProgressDart>();

  // --- New static methods ---

  static Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String password,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneDiffSnapshots', {
      'snapshot_id_1': snapshotId1,
      'snapshot_id_2': snapshotId2,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'snapshot_id_1': snapshotId1,
      'snapshot_id_2': snapshotId2,
      'password': password,
    });
    try {
      final result = await compute(_runDiffSnapshotsInBackground, requestJson);
      _ffiLogResult('RcloneDiffSnapshots', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneDiffSnapshots', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> forgetSnapshots({
    required List<String> snapshotIds,
    required String password,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneForgetSnapshots', {
      'count': snapshotIds.length,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'snapshot_ids': snapshotIds,
      'password': password,
    });
    try {
      final result = await compute(
        _runForgetSnapshotsInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneForgetSnapshots', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneForgetSnapshots', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneForgetByPolicy', {
      'policy': policy,
      'dry_run': dryRun,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'password': password,
      'policy': policy,
      'group_by': groupBy ?? {'host': true, 'path': true, 'tag': false},
      'dry_run': dryRun,
    });
    try {
      final result = await compute(_runForgetByPolicyInBackground, requestJson);
      _ffiLogResult('RcloneForgetByPolicy', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneForgetByPolicy', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String password,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneRewriteSnapshot', {
      'snapshot_id': snapshotId,
      'exclude_count': excludePaths.length,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotId,
      'exclude_paths': excludePaths,
      'password': password,
    });
    try {
      final result = await compute(
        _runRewriteSnapshotInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneRewriteSnapshot', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRewriteSnapshot', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String password,
    String? parentTreeId,
  }) async {
    final stopwatch = Stopwatch()..start();
    final request = {
      'snapshot_id': snapshotId,
      'file_path': filePath,
      'password': password,
      if (parentTreeId != null && parentTreeId.trim().isNotEmpty)
        'parent_tree_id': parentTreeId,
    };
    _ffiLogCall('RcloneExtractFileWithProgress', {
      'snapshotID': snapshotId,
      'file': filePath,
      if (parentTreeId != null && parentTreeId.trim().isNotEmpty)
        'parentTreeID': parentTreeId,
      'password': '***',
    });
    final requestJson = _targetedJson(request);
    try {
      final result = await compute(
        _runExtractFileWithProgressInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneExtractFileWithProgress', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExtractFileWithProgress', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getExtractProgress() async {
    try {
      final resultPtr = _rcloneGetExtractProgress();
      return _decodeJsonResponse(resultPtr);
    } catch (e, st) {
      _ffiLogError('RcloneGetExtractProgress', e, st);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String password,
    String? destPath,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneExtractSelection', {
      'snapshotID': snapshotId,
      'pathCount': paths.length,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotId,
      'paths': paths,
      'password': password,
      if (destPath != null) 'dest_path': destPath,
    });
    try {
      final result = await compute(
        _runExtractSelectionInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneExtractSelection', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExtractSelection', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String password,
  }) async {
    return {
      'success': false,
      'error': 'Browser snapshot archive downloads are only available in the web build.',
      'code': 'UNSUPPORTED_PLATFORM',
    };
  }

  static Future<Map<String, dynamic>> stageBackupUploadSession(
    List<Map<String, dynamic>> files,
  ) async {
    return {
      'success': false,
      'error': 'Browser upload sessions are only available in the standalone web build.',
      'code': 'UNSUPPORTED_PLATFORM',
    };
  }

  static Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String password,
    required String outputPath,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneExportSnapshotArchive', {
      'snapshot_id': snapshotId,
      'output_path': outputPath,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotId,
      'password': password,
      'output_path': outputPath,
    });
    try {
      final result = await compute(
        _runExportSnapshotArchiveInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneExportSnapshotArchive', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExportSnapshotArchive', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String password,
    required String directoryHandleToken,
    String? destPath,
  }) async {
    return {
      'success': false,
      'error': 'Direct browser folder restores are only available in the standalone web build.',
      'code': 'UNSUPPORTED_PLATFORM',
    };
  }

  static Future<Map<String, dynamic>> connect(
    String remote,
    String path,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneConnect', {'remote': remote, 'path': path});
    try {
      // Creating a backend can mean an SSH handshake or cloud API lookups.
      final result = await compute(_runStringFunctionInBackground, [
        'RcloneConnect',
        remote,
        path,
      ]);
      _ffiLogResult('RcloneConnect', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneConnect', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> listSnapshots() async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneListSnapshots');
    try {
      // A remote listing: one or more network round trips.
      final result = await compute(_runStringFunctionInBackground, [
        'RcloneListSnapshots',
      ]);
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
    try {
      final result = await compute(_runPrepareRepositoryInBackground, password);
      _ffiLogResult('RclonePrepareRepository', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RclonePrepareRepository', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getRepoStats(String password) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneGetRepoStats', {'password': '***'});
    final requestJson = _targetedJson({'password': password});
    try {
      final result = await compute(_runGetRepoStatsInBackground, requestJson);
      _ffiLogResult('RcloneGetRepoStats', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneGetRepoStats', e, st, stopwatch);
      rethrow;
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
    final requestJson = _targetedJson({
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
    try {
      // May open the repository (key derivation) and load the snapshot.
      final result = await compute(_runStringFunctionInBackground, [
        'RcloneGetSnapshot',
        snapshotID,
        password,
      ]);
      _ffiLogResult('RcloneGetSnapshot', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneGetSnapshot', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> backup(
    Map<String, dynamic> request,
  ) async {
    _ffiLogCall('RcloneBackup', request);
    final configJson = jsonEncode(request);
    return compute(_runAdvancedBackupInBackground, configJson);
  }

  /// Stops the running backup. A direct call like [getBackupProgress]: the
  /// Go side only takes a short mutex.
  static Future<Map<String, dynamic>> cancelBackup() async {
    try {
      return _decodeJsonResponse(_rcloneCancelBackup());
    } catch (e, st) {
      _ffiLogError('RcloneCancelBackup', e, st);
      rethrow;
    }
  }

  /// Stops the running engine operations of [kind] (an [EngineOperation]
  /// value, or '' for all). A direct call: the Go side only takes a mutex.
  static Future<Map<String, dynamic>> cancelOperation(String kind) async {
    try {
      return _callSyncFFI('SyncterCancelOperation', kind);
    } catch (e, st) {
      _ffiLogError('SyncterCancelOperation', e, st);
      rethrow;
    }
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
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneRestore', {
      'snapshotID': snapshotID,
      'dest': dest,
      'password': '***',
    });
    try {
      final result = await compute(_runRestoreInBackground, {
        'snapshotID': snapshotID,
        'dest': dest,
        'password': password,
      });
      _ffiLogResult('RcloneRestore', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRestore', e, st, stopwatch);
      rethrow;
    }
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
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneRestoreAdvanced', {
      'snapshotID': snapshotID,
      'dest': dest,
      'overwrite': overwrite,
      'dry_run': dryRun,
      'delete': delete,
      'sparse': sparse,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotID,
      'destination': dest,
      'password': password,
      'overwrite': overwrite,
      'dry_run': dryRun,
      'delete': delete,
      'confirm_delete': confirmDelete,
      'sparse': sparse,
    });
    try {
      final result = await compute(
        _runRestoreAdvancedInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneRestoreAdvanced', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRestoreAdvanced', e, st, stopwatch);
      rethrow;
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
    try {
      // Calibrates and runs the key derivation (seconds of CPU) and uploads.
      final result = await compute(_runStringFunctionInBackground, [
        'RcloneInit',
        remote,
        path,
        password,
      ]);
      _ffiLogResult('RcloneInit', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneInit', e, st);
      rethrow;
    }
  }

  /// Applies process-wide native settings: restic's local cache directory
  /// (index, snapshot and tree data then stay on disk instead of being
  /// downloaded on every repository open) and diagnostic logging, which is
  /// only enabled in debug builds because it writes repository locations to
  /// the system log. Call once per process before connecting.
  static Future<void> configure() async {
    try {
      final cacheRoot = await getApplicationCacheDirectory();
      final tempRoot = await getTemporaryDirectory();
      final result = _callSyncFFI(
        'SyncterConfigure',
        jsonEncode({
          'cache_dir': p.join(cacheRoot.path, 'restic'),
          'temp_dir': p.join(tempRoot.path, 'restic'),
          'debug_logging': kDebugMode,
        }),
      );
      if (result['success'] != true) {
        _ffiLog('SyncterConfigure failed: ${result['error']}');
      }
    } catch (e, st) {
      _ffiLogError('SyncterConfigure', e, st);
    }
    if (Platform.isMacOS || Platform.isLinux || Platform.isWindows) {
      // Tells the syncter CLI that the app is running, so it does not edit
      // the vault underneath the app.
      try {
        final supportDir = await getApplicationSupportDirectory();
        final lock = _callSyncFFI(
          'SyncterHoldAppLock',
          jsonEncode({'data_dir': supportDir.path}),
        );
        if (lock['success'] != true) {
          _ffiLog('SyncterHoldAppLock failed: ${lock['error']}');
        }
      } catch (e, st) {
        _ffiLogError('SyncterHoldAppLock', e, st);
      }
    }
  }

  static bool _schedulerLockHeld = false;

  /// Whether this process may run scheduled backups and folder syncs. False
  /// while `syncter daemon` holds scheduler.lock; callers try again on their
  /// next tick. Any other failure (e.g. an older library) allows scheduling,
  /// so schedules never silently stop.
  static Future<bool> holdSchedulerLock() async {
    if (_schedulerLockHeld) return true;
    if (!(Platform.isMacOS || Platform.isLinux || Platform.isWindows)) {
      return _schedulerLockHeld = true;
    }
    try {
      final supportDir = await getApplicationSupportDirectory();
      final lock = _callSyncFFI(
        'SyncterHoldSchedulerLock',
        jsonEncode({'data_dir': supportDir.path}),
      );
      if (lock['success'] == true) return _schedulerLockHeld = true;
      if (lock['code'] == 'LOCK_HELD') return false;
      _ffiLog('SyncterHoldSchedulerLock failed: ${lock['error']}');
    } catch (e, st) {
      _ffiLogError('SyncterHoldSchedulerLock', e, st);
    }
    return _schedulerLockHeld = true;
  }

  /// Reports the connected repository's on-disk layout:
  /// `{layout: standard|legacy, upgrade_available: bool}`. Lists the
  /// repository root, so it runs off the UI isolate.
  static Future<Map<String, dynamic>> repositoryLayout() {
    return compute(_runNoArgFunction, 'ResticRepositoryLayout');
  }

  /// Moves a legacy Syncter repository to the standard restic layout so the
  /// restic CLI can open it. Poll [upgradeRepositoryLayoutProgress] meanwhile.
  static Future<Map<String, dynamic>> upgradeRepositoryLayout({
    required String password,
  }) {
    return _callJsonFunctionAsync('ResticUpgradeRepositoryLayout', {
      'password': password,
      'confirm': true,
    });
  }

  /// Cheap progress poll (`{active, total, moved}`) for a running upgrade.
  static Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress() async {
    return _runNoArgFunction('ResticUpgradeRepositoryLayoutProgress');
  }

  static Future<Map<String, dynamic>> check(String password) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('ResticCheck', {'password': '***'});
    try {
      final result = await compute(_runCheckInBackground, password);
      _ffiLogResult('ResticCheck', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticCheck', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> prune(
    String password,
    String unusedPercent,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('ResticPrune', {
      'password': '***',
      'unusedPercent': unusedPercent,
    });
    try {
      final result = await compute(_runPruneInBackground, {
        'password': password,
        'unusedPercent': unusedPercent,
      });
      _ffiLogResult('ResticPrune', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticPrune', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> pruneAdvanced({
    required String password,
    String unusedPercent = '5',
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('ResticPruneAdvanced', {
      'unusedPercent': unusedPercent,
      'dryRun': dryRun,
      'repackCacheableOnly': repackCacheableOnly,
      'repackUncompressed': repackUncompressed,
      'password': '***',
    });
    final requestJson = _targetedJson({
      'password': password,
      'unused_percent': unusedPercent,
      'dry_run': dryRun,
      'repack_cacheable_only': repackCacheableOnly,
      'repack_uncompressed': repackUncompressed,
      'max_repack_bytes': maxRepackBytes,
      'small_pack_bytes': smallPackBytes,
    });
    try {
      final result = await compute(_runPruneAdvancedInBackground, requestJson);
      _ffiLogResult('ResticPruneAdvanced', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticPruneAdvanced', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> _callJsonFunctionAsync(
    String functionName,
    Map<String, dynamic> request,
  ) {
    return compute(_runJsonFunctionInBackground, {
      'function': functionName,
      'input': _targetedJson(request),
    });
  }

  /// [request] as JSON, naming the repository the calling zone targets.
  static String _targetedJson(Map<String, dynamic> request) =>
      jsonEncode(withRepositoryTarget(request));

  static Future<Map<String, dynamic>> listRepositoryKeys(String password) {
    return _callJsonFunctionAsync('ResticListKeys', {'password': password});
  }

  static Future<Map<String, dynamic>> addRepositoryKey({
    required String password,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) {
    return _callJsonFunctionAsync('ResticAddKey', {
      'password': password,
      'new_password': newPassword,
      'username': username,
      'hostname': hostname,
    });
  }

  static Future<Map<String, dynamic>> removeRepositoryKey({
    required String password,
    required String id,
  }) {
    return _callJsonFunctionAsync('ResticRemoveKey', {
      'password': password,
      'id': id,
    });
  }

  // Cancel and progress only take a short mutex on the Go side, so call them
  // directly like getBackupProgress instead of spawning an isolate per poll.
  static Future<Map<String, dynamic>> cancelCopy() async {
    return _runCancelCopyInBackground('');
  }

  static Future<Map<String, dynamic>> copyProgress() async {
    return _runCopyProgressInBackground('');
  }

  static Future<Map<String, dynamic>> checkAdvanced({
    required String password,
    bool readData = false,
  }) {
    return _callJsonFunctionAsync('ResticCheckAdvanced', {
      'password': password,
      'read_data': readData,
    });
  }

  static Future<Map<String, dynamic>> rclonePublicShareLink({
    required String remote,
    required String path,
    required String localPath,
    int expireSeconds = 604800,
  }) {
    return _callJsonFunctionAsync('RclonePublicShareLink', {
      'remote': remote,
      'path': path,
      'local_path': localPath,
      'expire_seconds': expireSeconds,
    });
  }

  static Future<Map<String, dynamic>> startWebDav(String password) {
    return _callJsonFunctionAsync('WebDAVStart', {'password': password});
  }

  static Future<Map<String, dynamic>> stopWebDav() {
    return _callJsonFunctionAsync('WebDAVStop', const {});
  }

  static Future<Map<String, dynamic>> repairSnapshots({
    required String password,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) {
    return _callJsonFunctionAsync('ResticRepairSnapshots', {
      'password': password,
      'snapshot_ids': snapshotIds,
      'dry_run': dryRun,
      'forget': forget,
      'confirm': confirm,
    });
  }

  static Future<Map<String, dynamic>> repairRepositoryIndex({
    required String password,
    bool readAllPacks = false,
    bool confirm = false,
  }) {
    return _callJsonFunctionAsync('ResticRepairIndex', {
      'password': password,
      'read_all_packs': readAllPacks,
      'confirm': confirm,
    });
  }

  static Future<Map<String, dynamic>> unlockRepository({
    required String password,
    bool removeAll = false,
    bool confirm = false,
  }) {
    return _callJsonFunctionAsync('ResticUnlock', {
      'password': password,
      'remove_all': removeAll,
      'confirm': confirm,
    });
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
  }) {
    return _callJsonFunctionAsync('ResticCopy', {
      'source_remote': sourceRemote,
      'source_path': sourcePath,
      'source_password': sourcePassword,
      'destination_remote': destinationRemote,
      'destination_path': destinationPath,
      'destination_password': destinationPassword,
      'snapshot_ids': snapshotIds,
      'host': host,
      'path': path,
      'tags': tags,
    });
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
      // Remote configs contain passwords, API keys, and OAuth tokens. Only
      // log the shape of the config, never its values.
      'configKeys': config.keys.toList()..sort(),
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
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneExtractFile', {
      'snapshotID': snapshotID,
      'file': filePath,
      'password': '***',
    });
    try {
      final result = await compute(_runExtractFileInBackground, {
        'snapshotID': snapshotID,
        'filePath': filePath,
        'password': password,
      });
      _ffiLogResult('RcloneExtractFile', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExtractFile', e, st);
      rethrow;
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

  // ── Sync operations (rclone sync/copy/bisync) ──

  static Future<Map<String, dynamic>> rcloneSync({
    required String sourcePath,
    required String destPath,
    bool deleteAtDest = true,
    bool copyEmptyDirs = false,
  }) async {
    final requestJson = jsonEncode({
      'source_path': sourcePath,
      'dest_path': destPath,
      'delete_mode': deleteAtDest ? 'delete' : 'keep',
      'copy_empty_dirs': copyEmptyDirs,
    });
    return _callInBackground('RcloneSync', requestJson);
  }

  static Future<Map<String, dynamic>> rcloneCopy({
    required String sourcePath,
    required String destPath,
    bool copyEmptyDirs = false,
  }) async {
    final requestJson = jsonEncode({
      'source_path': sourcePath,
      'dest_path': destPath,
      'delete_mode': 'keep',
      'copy_empty_dirs': copyEmptyDirs,
    });
    return _callInBackground('RcloneSync', requestJson);
  }

  static Future<Map<String, dynamic>> rcloneBisync({
    required String path1,
    required String path2,
    String conflictResolve = 'newer',
    bool dryRun = false,
  }) async {
    final requestJson = jsonEncode({
      'path1': path1,
      'path2': path2,
      'conflict_resolve': conflictResolve,
      'dry_run': dryRun,
    });
    return _callInBackground('RcloneBisync', requestJson);
  }

  static Future<Map<String, dynamic>> rcloneCheckRemote({
    required String sourcePath,
    required String destPath,
  }) async {
    final requestJson = jsonEncode({
      'source_path': sourcePath,
      'dest_path': destPath,
    });
    return _callInBackground('RcloneCheckRemote', requestJson);
  }

  static Map<String, dynamic> rcloneGetSyncProgress() {
    try {
      final lib = loadLibrary();
      final fn = lib
          .lookup<NativeFunction<Pointer<Utf8> Function()>>(
            'RcloneGetSyncProgress',
          )
          .asFunction<Pointer<Utf8> Function()>();
      return _decodeJsonResponse(fn());
    } catch (e, st) {
      _ffiLogError('RcloneGetSyncProgress', e, st);
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Starts a working-folder Copy/Mirror run. Returns immediately with
  /// `{runId}`; poll with [pollFolderSync] and stop with [cancelFolderSync].
  static Map<String, dynamic> startFolderSync(Map<String, dynamic> request) {
    return _callSyncFFI('SyncStart', jsonEncode(request));
  }

  // SyncPoll and SyncCancel take the bare run ID, not a JSON object.
  static Map<String, dynamic> pollFolderSync(String runId) {
    return _callSyncFFI('SyncPoll', runId);
  }

  static Map<String, dynamic> cancelFolderSync(String runId) {
    return _callSyncFFI('SyncCancel', runId);
  }

  static Map<String, dynamic> resolveFolderSyncConflict(
    Map<String, dynamic> request,
  ) {
    return _callSyncFFI('SyncResolveConflict', jsonEncode(request));
  }

  /// [_callSyncFFI] for exports that run a whole transfer: in a background
  /// isolate, so the UI (and progress polling) keeps running meanwhile.
  static Future<Map<String, dynamic>> _callInBackground(
    String functionName,
    String inputJson,
  ) async {
    try {
      return await compute(_runJsonFunctionInBackground, {
        'function': functionName,
        'input': inputJson,
      });
    } catch (e, st) {
      _ffiLogError(functionName, e, st);
      return {'success': false, 'error': e.toString(), 'code': 'FFI_ERROR'};
    }
  }

  static Map<String, dynamic> _callSyncFFI(
    String functionName,
    String inputJson,
  ) {
    try {
      final lib = loadLibrary();
      final fn = lib
          .lookup<NativeFunction<Pointer<Utf8> Function(Pointer<Utf8>)>>(
            functionName,
          )
          .asFunction<Pointer<Utf8> Function(Pointer<Utf8>)>();
      final inputPtr = inputJson.toNativeUtf8();
      try {
        return _decodeJsonResponse(fn(inputPtr));
      } finally {
        malloc.free(inputPtr);
      }
    } catch (e, st) {
      _ffiLogError(functionName, e, st);
      return {'success': false, 'error': e.toString(), 'code': 'FFI_ERROR'};
    }
  }
}
