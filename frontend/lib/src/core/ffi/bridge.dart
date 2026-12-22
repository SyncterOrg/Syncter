import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart'
    show compute, debugPrint, kDebugMode, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../features/dashboard/data/current_device_name.dart';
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

typedef RcloneBackupAdvancedFunc = Pointer<Utf8> Function(Pointer<Utf8> input);
typedef RcloneBackupAdvanced = Pointer<Utf8> Function(Pointer<Utf8> input);

typedef RcloneGetBackupProgressFunc = Pointer<Utf8> Function();
typedef RcloneGetBackupProgress = Pointer<Utf8> Function();

typedef RcloneRestoreFunc = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> dest,
  Pointer<Utf8> backupId,
);
typedef RcloneRestore = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> dest,
  Pointer<Utf8> backupId,
);

typedef RcloneRestoreAdvancedFunc = Pointer<Utf8> Function(Pointer<Utf8> input);
typedef RcloneRestoreAdvanced = Pointer<Utf8> Function(Pointer<Utf8> input);

typedef ResticCheckFunc = Pointer<Utf8> Function(Pointer<Utf8> backupId);
typedef ResticCheck = Pointer<Utf8> Function(Pointer<Utf8> backupId);

typedef ResticPruneFunc = Pointer<Utf8> Function(
  Pointer<Utf8> backupId,
  Pointer<Utf8> unusedPercent,
);
typedef ResticPrune = Pointer<Utf8> Function(
  Pointer<Utf8> backupId,
  Pointer<Utf8> unusedPercent,
);

typedef ResticPruneAdvancedFunc = Pointer<Utf8> Function(Pointer<Utf8> input);
typedef ResticPruneAdvanced = Pointer<Utf8> Function(Pointer<Utf8> input);

typedef RcloneDisconnectFunc = Pointer<Utf8> Function();
typedef RcloneDisconnect = Pointer<Utf8> Function();

typedef RcloneUpdateOptimizationSettingsFunc = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);
typedef RcloneUpdateOptimizationSettings = Pointer<Utf8> Function(
  Pointer<Utf8> inputJSON,
);

typedef RcloneListDirFunc = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> browseDir,
  Pointer<Utf8> backupId,
);
typedef RcloneListDir = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> browseDir,
  Pointer<Utf8> backupId,
);

typedef RcloneExtractFileFunc = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> filePath,
  Pointer<Utf8> backupId,
);
typedef RcloneExtractFile = Pointer<Utf8> Function(
  Pointer<Utf8> snapshotID,
  Pointer<Utf8> filePath,
  Pointer<Utf8> backupId,
);

typedef RclonePrepareRepositoryFunc = Pointer<Utf8> Function(
  Pointer<Utf8> backupId,
);
typedef RclonePrepareRepository = Pointer<Utf8> Function(
  Pointer<Utf8> backupId,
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

/// Overwrites an input string. A request can hold a password or a recovery key,
/// which must not stay in memory another allocation gets.
@visibleForTesting
void wipeFfiInput(Pointer<Utf8> ptr) {
  if (ptr == nullptr) return;
  final length = ptr.length;
  ptr.cast<Uint8>().asTypedList(length).fillRange(0, length, 0);
}

void _freeFfiInput(Pointer<Utf8> ptr) {
  wipeFfiInput(ptr);
  malloc.free(ptr);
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
      .lookup<NativeFunction<RcloneBackupAdvancedFunc>>(
        'RcloneBackupAdvancedByBackup',
      )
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
    _freeFfiInput(inputPtr);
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
      .lookup<NativeFunction<RcloneRestoreFunc>>('RcloneRestoreByBackup')
      .asFunction<RcloneRestore>();
  final idPtr = args['snapshotID']!.toNativeUtf8();
  final destPtr = args['dest']!.toNativeUtf8();
  final backupIdPtr = args['backupId']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(restore(idPtr, destPtr, backupIdPtr));
  } finally {
    _freeFfiInput(idPtr);
    _freeFfiInput(destPtr);
    _freeFfiInput(backupIdPtr);
  }
}

Map<String, dynamic> _runRestoreAdvancedInBackground(String inputJson) {
  final lib = loadLibrary();
  final restore = lib
      .lookup<NativeFunction<RcloneRestoreAdvancedFunc>>(
        'RcloneRestoreAdvancedByBackup',
      )
      .asFunction<RcloneRestoreAdvanced>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(restore(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runCheckInBackground(String backupId) {
  final lib = loadLibrary();
  final check = lib
      .lookup<NativeFunction<ResticCheckFunc>>('ResticCheckByBackup')
      .asFunction<ResticCheck>();
  final backupIdPtr = backupId.toNativeUtf8();
  try {
    return _decodeJsonResponse(check(backupIdPtr));
  } finally {
    _freeFfiInput(backupIdPtr);
  }
}

Map<String, dynamic> _runPruneAdvancedInBackground(String inputJson) {
  final lib = loadLibrary();
  final prune = lib
      .lookup<NativeFunction<ResticPruneAdvancedFunc>>(
        'ResticPruneAdvancedByBackup',
      )
      .asFunction<ResticPruneAdvanced>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(prune(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runPruneInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final prune = lib
      .lookup<NativeFunction<ResticPruneFunc>>('ResticPruneByBackup')
      .asFunction<ResticPrune>();
  final backupIdPtr = args['backupId']!.toNativeUtf8();
  final percentPtr = args['unusedPercent']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(prune(backupIdPtr, percentPtr));
  } finally {
    _freeFfiInput(backupIdPtr);
    _freeFfiInput(percentPtr);
  }
}

Map<String, dynamic> _runListDirInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final listDir = lib
      .lookup<NativeFunction<RcloneListDirFunc>>('RcloneListDirByBackup')
      .asFunction<RcloneListDir>();
  final idPtr = args['snapshotID']!.toNativeUtf8();
  final dirPtr = args['browseDir']!.toNativeUtf8();
  final backupIdPtr = args['backupId']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(listDir(idPtr, dirPtr, backupIdPtr));
  } finally {
    _freeFfiInput(idPtr);
    _freeFfiInput(dirPtr);
    _freeFfiInput(backupIdPtr);
  }
}

Map<String, dynamic> _runGetSnapshotSummariesBatchInBackground(
  String inputJson,
) {
  final lib = loadLibrary();
  final getSnapshotSummariesBatch = lib
      .lookup<NativeFunction<RcloneGetSnapshotSummariesBatchFunc>>(
        'RcloneGetSnapshotSummariesBatchByBackup',
      )
      .asFunction<RcloneGetSnapshotSummariesBatch>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(getSnapshotSummariesBatch(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runExtractFileInBackground(Map<String, String> args) {
  final lib = loadLibrary();
  final extractFile = lib
      .lookup<NativeFunction<RcloneExtractFileFunc>>(
        'RcloneExtractFileByBackup',
      )
      .asFunction<RcloneExtractFile>();
  final idPtr = args['snapshotID']!.toNativeUtf8();
  final pathPtr = args['filePath']!.toNativeUtf8();
  final backupIdPtr = args['backupId']!.toNativeUtf8();
  try {
    return _decodeJsonResponse(extractFile(idPtr, pathPtr, backupIdPtr));
  } finally {
    _freeFfiInput(idPtr);
    _freeFfiInput(pathPtr);
    _freeFfiInput(backupIdPtr);
  }
}

Map<String, dynamic> _runGetRepoStatsInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneGetRepoStatsFunc>>(
        'RcloneGetRepoStatsByBackup',
      )
      .asFunction<RcloneGetRepoStats>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runPrepareRepositoryInBackground(String backupId) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RclonePrepareRepositoryFunc>>(
        'RclonePrepareRepositoryByBackup',
      )
      .asFunction<RclonePrepareRepository>();
  final backupIdPtr = backupId.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(backupIdPtr));
  } finally {
    _freeFfiInput(backupIdPtr);
  }
}

// --- Background isolate runners for new FFI exports ---

Map<String, dynamic> _runDiffSnapshotsInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneDiffSnapshotsFunc>>(
        'RcloneDiffSnapshotsByBackup',
      )
      .asFunction<RcloneDiffSnapshots>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runForgetSnapshotsInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneForgetSnapshotsFunc>>(
        'RcloneForgetSnapshotsByBackup',
      )
      .asFunction<RcloneForgetSnapshotsDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runForgetByPolicyInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneForgetByPolicyFunc>>(
        'RcloneForgetByPolicyByBackup',
      )
      .asFunction<RcloneForgetByPolicyDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runRewriteSnapshotInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneRewriteSnapshotFunc>>(
        'RcloneRewriteSnapshotByBackup',
      )
      .asFunction<RcloneRewriteSnapshotDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runExtractFileWithProgressInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneExtractFileWithProgressFunc>>(
        'RcloneExtractFileWithProgressByBackup',
      )
      .asFunction<RcloneExtractFileWithProgressDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runExtractSelectionInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneExtractSelectionFunc>>(
        'RcloneExtractSelectionByBackup',
      )
      .asFunction<RcloneExtractSelectionDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
  }
}

Map<String, dynamic> _runExportSnapshotArchiveInBackground(String inputJson) {
  final lib = loadLibrary();
  final fn = lib
      .lookup<NativeFunction<RcloneExportSnapshotArchiveFunc>>(
        'RcloneExportSnapshotArchiveByBackup',
      )
      .asFunction<RcloneExportSnapshotArchiveDart>();
  final inputPtr = inputJson.toNativeUtf8();
  try {
    return _decodeJsonResponse(fn(inputPtr));
  } finally {
    _freeFfiInput(inputPtr);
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
      _freeFfiInput(arg);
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
    _freeFfiInput(inputPtr);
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
    required String backupId,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneDiffSnapshotsByBackup', {
      'snapshot_id_1': snapshotId1,
      'snapshot_id_2': snapshotId2,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'snapshot_id_1': snapshotId1,
      'snapshot_id_2': snapshotId2,
      'backupId': backupId,
    });
    try {
      final result = await compute(_runDiffSnapshotsInBackground, requestJson);
      _ffiLogResult('RcloneDiffSnapshotsByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneDiffSnapshotsByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> forgetSnapshots({
    required List<String> snapshotIds,
    required String backupId,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneForgetSnapshotsByBackup', {
      'count': snapshotIds.length,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'snapshot_ids': snapshotIds,
      'backupId': backupId,
    });
    try {
      final result = await compute(
        _runForgetSnapshotsInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneForgetSnapshotsByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneForgetSnapshotsByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    Map<String, dynamic>? filter,
    bool dryRun = false,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneForgetByPolicyByBackup', {
      'policy': policy,
      'dry_run': dryRun,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'backupId': backupId,
      'policy': policy,
      'group_by': groupBy ?? {'host': true, 'path': true, 'tag': false},
      if (filter != null) 'filter': filter,
      'dry_run': dryRun,
    });
    try {
      final result = await compute(_runForgetByPolicyInBackground, requestJson);
      _ffiLogResult('RcloneForgetByPolicyByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneForgetByPolicyByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String backupId,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneRewriteSnapshotByBackup', {
      'snapshot_id': snapshotId,
      'exclude_count': excludePaths.length,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotId,
      'exclude_paths': excludePaths,
      'backupId': backupId,
    });
    try {
      final result = await compute(
        _runRewriteSnapshotInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneRewriteSnapshotByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRewriteSnapshotByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async {
    final stopwatch = Stopwatch()..start();
    final request = {
      'snapshot_id': snapshotId,
      'file_path': filePath,
      'backupId': backupId,
      if (parentTreeId != null && parentTreeId.trim().isNotEmpty)
        'parent_tree_id': parentTreeId,
    };
    _ffiLogCall('RcloneExtractFileWithProgressByBackup', {
      'snapshotID': snapshotId,
      'file': filePath,
      if (parentTreeId != null && parentTreeId.trim().isNotEmpty)
        'parentTreeID': parentTreeId,
      'backupId': backupId,
    });
    final requestJson = _targetedJson(request);
    try {
      final result = await compute(
        _runExtractFileWithProgressInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneExtractFileWithProgressByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExtractFileWithProgressByBackup', e, st, stopwatch);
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
    required String backupId,
    String? destPath,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneExtractSelectionByBackup', {
      'snapshotID': snapshotId,
      'pathCount': paths.length,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotId,
      'paths': paths,
      'backupId': backupId,
      if (destPath != null) 'dest_path': destPath,
    });
    try {
      final result = await compute(
        _runExtractSelectionInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneExtractSelectionByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExtractSelectionByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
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
    required String backupId,
    required String outputPath,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneExportSnapshotArchiveByBackup', {
      'snapshot_id': snapshotId,
      'output_path': outputPath,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotId,
      'backupId': backupId,
      'output_path': outputPath,
    });
    try {
      final result = await compute(
        _runExportSnapshotArchiveInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneExportSnapshotArchiveByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExportSnapshotArchiveByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String backupId,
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
    final override = debugSyncCallOverride;
    if (override != null) {
      return override(
        'RcloneConnect',
        jsonEncode({'remote': remote, 'path': path}),
      );
    }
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

  static Future<Map<String, dynamic>> prepareRepository(String backupId) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RclonePrepareRepositoryByBackup', {'backupId': backupId});
    try {
      final result = await compute(_runPrepareRepositoryInBackground, backupId);
      _ffiLogResult('RclonePrepareRepositoryByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RclonePrepareRepositoryByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getRepoStats(String backupId) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneGetRepoStatsByBackup', {'backupId': backupId});
    final requestJson = _targetedJson({'backupId': backupId});
    try {
      final result = await compute(_runGetRepoStatsInBackground, requestJson);
      _ffiLogResult('RcloneGetRepoStatsByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneGetRepoStatsByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneGetSnapshotSummariesBatchByBackup', {
      'snapshotCount': snapshotIDs.length,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'snapshotIDs': snapshotIDs,
      'backupId': backupId,
    });
    try {
      final result = await compute(
        _runGetSnapshotSummariesBatchInBackground,
        requestJson,
      );
      _ffiLogResult(
        'RcloneGetSnapshotSummariesBatchByBackup',
        result,
        stopwatch,
      );
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneGetSnapshotSummariesBatchByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneGetSnapshotByBackup', {
      'snapshotID': snapshotID,
      'backupId': backupId,
    });
    try {
      // May open the repository (key derivation) and load the snapshot.
      final result = await compute(_runStringFunctionInBackground, [
        'RcloneGetSnapshotByBackup',
        snapshotID,
        backupId,
      ]);
      _ffiLogResult('RcloneGetSnapshotByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneGetSnapshotByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> backup(
    Map<String, dynamic> request,
  ) async {
    _ffiLogCall('RcloneBackupAdvancedByBackup', request);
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
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneRestoreByBackup', {
      'snapshotID': snapshotID,
      'dest': dest,
      'backupId': backupId,
    });
    try {
      final result = await compute(_runRestoreInBackground, {
        'snapshotID': snapshotID,
        'dest': dest,
        'backupId': backupId,
      });
      _ffiLogResult('RcloneRestoreByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRestoreByBackup', e, st, stopwatch);
      rethrow;
    }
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
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneRestoreAdvancedByBackup', {
      'snapshotID': snapshotID,
      'dest': dest,
      'overwrite': overwrite,
      'dry_run': dryRun,
      'delete': delete,
      'sparse': sparse,
      'includePaths': includePaths.length,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'snapshot_id': snapshotID,
      'destination': dest,
      'backupId': backupId,
      'overwrite': overwrite,
      'dry_run': dryRun,
      'delete': delete,
      'confirm_delete': confirmDelete,
      'sparse': sparse,
      if (includePaths.isNotEmpty) 'include_paths': includePaths,
      if (resumeFile.isNotEmpty) 'resume_file': resumeFile,
    });
    try {
      final result = await compute(
        _runRestoreAdvancedInBackground,
        requestJson,
      );
      _ffiLogResult('RcloneRestoreAdvancedByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneRestoreAdvancedByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> initRepository(
    String remote,
    String path,
    String backupId,
  ) async {
    _ffiLogCall('RcloneInitForBackup', {
      'remote': remote,
      'path': path,
      'backupId': backupId,
    });
    try {
      // Calibrates and runs the key derivation (seconds of CPU) and uploads.
      final result = await compute(_runStringFunctionInBackground, [
        'RcloneInitForBackup',
        remote,
        path,
        backupId,
      ]);
      _ffiLogResult('RcloneInitForBackup', result);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneInitForBackup', e, st);
      rethrow;
    }
  }

  @visibleForTesting
  static Map<String, Object> engineConfiguration({
    required String cacheRoot,
    required String tempRoot,
    required String? deviceName,
  }) => {
    'cache_dir': p.join(cacheRoot, 'restic'),
    'temp_dir': p.join(tempRoot, 'restic'),
    // Left out when unknown: the engine then keeps the name it has.
    'device_name': ?deviceName,
    'debug_logging': kDebugMode,
  };

  /// Applies process-wide native settings: restic's local cache directory
  /// (index, snapshot and tree data then stay on disk instead of being
  /// downloaded on every repository open) and diagnostic logging, which is
  /// only enabled in debug builds because it writes repository locations to
  /// the system log. A phone has no host name of its own, so its versions
  /// carry the name it shows to people. Call once per process before
  /// connecting.
  static Future<void> configure() async {
    try {
      final cacheRoot = await getApplicationCacheDirectory();
      final tempRoot = await getTemporaryDirectory();
      final result = _callSyncFFI(
        'SyncterConfigure',
        jsonEncode(
          engineConfiguration(
            cacheRoot: cacheRoot.path,
            tempRoot: tempRoot.path,
            deviceName: await currentDeviceName(),
          ),
        ),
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
    required String backupId,
  }) {
    return _callJsonFunctionAsync('ResticUpgradeRepositoryLayoutByBackup', {
      'backupId': backupId,
      'confirm': true,
    });
  }

  /// Cheap progress poll (`{active, total, moved}`) for a running upgrade.
  static Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress() async {
    return _runNoArgFunction('ResticUpgradeRepositoryLayoutProgress');
  }

  static Future<Map<String, dynamic>> check(String backupId) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('ResticCheckByBackup', {'backupId': backupId});
    try {
      final result = await compute(_runCheckInBackground, backupId);
      _ffiLogResult('ResticCheckByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticCheckByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> prune(
    String backupId,
    String unusedPercent,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('ResticPruneByBackup', {
      'backupId': backupId,
      'unusedPercent': unusedPercent,
    });
    try {
      final result = await compute(_runPruneInBackground, {
        'backupId': backupId,
        'unusedPercent': unusedPercent,
      });
      _ffiLogResult('ResticPruneByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticPruneByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> pruneAdvanced({
    required String backupId,
    String unusedPercent = '5',
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('ResticPruneAdvancedByBackup', {
      'unusedPercent': unusedPercent,
      'dryRun': dryRun,
      'repackCacheableOnly': repackCacheableOnly,
      'repackUncompressed': repackUncompressed,
      'backupId': backupId,
    });
    final requestJson = _targetedJson({
      'backupId': backupId,
      'unused_percent': unusedPercent,
      'dry_run': dryRun,
      'repack_cacheable_only': repackCacheableOnly,
      'repack_uncompressed': repackUncompressed,
      'max_repack_bytes': maxRepackBytes,
      'small_pack_bytes': smallPackBytes,
    });
    try {
      final result = await compute(_runPruneAdvancedInBackground, requestJson);
      _ffiLogResult('ResticPruneAdvancedByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('ResticPruneAdvancedByBackup', e, st, stopwatch);
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> _callJsonFunctionAsync(
    String functionName,
    Map<String, dynamic> request,
  ) async {
    final override = debugSyncCallOverride;
    if (override != null) return override(functionName, _targetedJson(request));
    return compute(_runJsonFunctionInBackground, {
      'function': functionName,
      'input': _targetedJson(request),
    });
  }

  /// [request] as JSON, naming the repository the calling zone targets.
  static String _targetedJson(Map<String, dynamic> request) =>
      jsonEncode(withRepositoryTarget(request));

  /// Presence check for `.gitignore` / `.stignore` / `.syncterignore`
  /// Local paths on native; the wasm build passes uploaded
  /// relative file names instead.
  static Future<Map<String, dynamic>> detectIgnoreFiles(
    Map<String, dynamic> request,
  ) {
    return _callJsonFunctionAsync('RcloneDetectIgnoreFiles', request);
  }

  static Future<Map<String, dynamic>> listRepositoryKeys(String backupId) {
    return _callJsonFunctionAsync('ResticListKeysByBackup', {
      'backupId': backupId,
    });
  }

  static Future<Map<String, dynamic>> addRepositoryKey({
    required String backupId,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) {
    return _callJsonFunctionAsync('ResticAddKeyByBackup', {
      'backupId': backupId,
      'new_password': newPassword,
      'username': username,
      'hostname': hostname,
    });
  }

  static Future<Map<String, dynamic>> removeRepositoryKey({
    required String backupId,
    required String id,
  }) {
    return _callJsonFunctionAsync('ResticRemoveKeyByBackup', {
      'backupId': backupId,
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
    required String backupId,
    bool readData = false,
  }) {
    return _callJsonFunctionAsync('ResticCheckAdvancedByBackup', {
      'backupId': backupId,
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
    required String backupId,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) {
    return _callJsonFunctionAsync('ResticRepairSnapshotsByBackup', {
      'backupId': backupId,
      'snapshot_ids': snapshotIds,
      'dry_run': dryRun,
      'forget': forget,
      'confirm': confirm,
    });
  }

  static Future<Map<String, dynamic>> repairRepositoryIndex({
    required String backupId,
    bool readAllPacks = false,
    bool confirm = false,
  }) {
    return _callJsonFunctionAsync('ResticRepairIndexByBackup', {
      'backupId': backupId,
      'read_all_packs': readAllPacks,
      'confirm': confirm,
    });
  }

  static Future<Map<String, dynamic>> unlockRepository({
    required String backupId,
    bool removeAll = false,
    bool confirm = false,
  }) {
    return _callJsonFunctionAsync('ResticUnlockByBackup', {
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
  }) {
    return _callJsonFunctionAsync('ResticCopyByBackups', {
      'source_remote': sourceRemote,
      'source_path': sourcePath,
      'sourceBackupId': sourceBackupId,
      'destination_remote': destinationRemote,
      'destination_path': destinationPath,
      'destinationBackupId': destinationBackupId,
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

  /// Runs a vault export (`VaultStatus`, `VaultCreateLocal`, ...) with its
  /// JSON input. Vault exports hold the key inside the engine.
  static Future<Map<String, dynamic>> vaultCall(
    String export,
    Map<String, dynamic> input,
  ) {
    return _callInBackground(export, jsonEncode(input));
  }

  /// Calls an account export. Inputs carry passwords and codes, so this never
  /// logs them.
  static Future<Map<String, dynamic>> accountCall(
    String export,
    Map<String, dynamic> input,
  ) {
    return _callInBackground(export, jsonEncode(input));
  }

  /// Stores the access key of an existing backup from its recovery key. The
  /// engine checks the key against the backup before it keeps anything.
  static Future<Map<String, dynamic>> keyStoreConnectWithRecoveryKey({
    required String backupId,
    required String recoveryKey,
    required String remote,
    required String path,
    String workspaceId = '',
  }) async {
    _ffiLogCall('KeyStoreConnectWithRecoveryKey', {
      'backupId': backupId,
      'recoveryKey': '***',
    });
    final result = await _callInBackground(
      'KeyStoreConnectWithRecoveryKey',
      jsonEncode({
        'backupId': backupId,
        'recoveryKey': recoveryKey,
        'remote': remote,
        'path': path,
        if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
      }),
    );
    _ffiLogResult('KeyStoreConnectWithRecoveryKey', result);
    return result;
  }

  /// Stores the access key of an existing backup, typed once by the person.
  /// The key is never returned.
  static Future<Map<String, dynamic>> keyStoreConnectBackup(
    String backupId,
    String password, {
    String workspaceId = '',
  }) async {
    _ffiLogCall('KeyStoreConnectBackup', {
      'backupId': backupId,
      'password': '***',
    });
    final result = await _callInBackground(
      'KeyStoreConnectBackup',
      jsonEncode({
        'backupId': backupId,
        'password': password,
        if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
      }),
    );
    _ffiLogResult('KeyStoreConnectBackup', result);
    return result;
  }

  /// Drops a storage login no backup uses. A login a backup uses answers
  /// `LOGIN_IN_USE`.
  static Future<Map<String, dynamic>> keyStoreForgetLogin(String token) async {
    _ffiLogCall('KeyStoreForgetLogin', {'token': '***'});
    final result = await _callInBackground(
      'KeyStoreForgetLogin',
      jsonEncode({'token': token}),
    );
    _ffiLogResult('KeyStoreForgetLogin', result);
    return result;
  }

  /// Stores a storage login in the key store once, under the connection
  /// token, and registers the remote. Later connects use
  /// [registerRemoteByLogin], so the app never sends the login again. Another
  /// server's or person's login under this name is replaced only with
  /// [reconnect]; without it the engine answers `LOGIN_EXISTS`.
  static Future<Map<String, dynamic>> registerRemote(
    String remoteName,
    Map<String, String> config, {
    String workspaceId = '',
    bool reconnect = false,
  }) async {
    _ffiLogCall('KeyStoreRegisterLogin', {
      'remote': remoteName,
      // Remote configs contain passwords, API keys, and OAuth tokens. Only
      // log the shape of the config, never its values.
      'configKeys': config.keys.toList()..sort(),
    });
    final configJson = jsonEncode({
      'remoteName': remoteName,
      'config': config,
      // Empty for Personal; a workspace login is kept in that workspace only.
      if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
      if (reconnect) 'reconnect': true,
    });
    final result = await _callInBackground('KeyStoreRegisterLogin', configJson);
    _ffiLogResult('KeyStoreRegisterLogin', result);
    return result;
  }

  /// Registers [remoteName] from the login the key store holds for it.
  static Future<Map<String, dynamic>> registerRemoteByLogin(
    String remoteName, {
    String workspaceId = '',
  }) async {
    _ffiLogCall('RcloneRegisterRemoteByLogin', {'remote': remoteName});
    final result = await _callInBackground(
      'RcloneRegisterRemoteByLogin',
      jsonEncode({
        'remoteName': remoteName,
        if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
      }),
    );
    _ffiLogResult('RcloneRegisterRemoteByLogin', result);
    return result;
  }

  /// Reads the non-secret fields of the login under [token]. No key,
  /// password or token comes back.
  static Future<Map<String, dynamic>> keyStoreLoginDisplay(String token) async {
    _ffiLogCall('KeyStoreLoginDisplay', {'token': token});
    final result = _callSyncFFI(
      'KeyStoreLoginDisplay',
      jsonEncode({'token': token}),
    );
    _ffiLogResult('KeyStoreLoginDisplay', result);
    return result;
  }

  /// Sends only the changed fields of the login under [token]. An empty value
  /// removes its field; a field left out keeps its secret.
  static Future<Map<String, dynamic>> keyStoreLoginUpdate(
    String token,
    Map<String, String> changed,
  ) async {
    // Values are secrets: log the keys only.
    _ffiLogCall('KeyStoreLoginUpdate', {
      'token': token,
      'configKeys': changed.keys.toList()..sort(),
    });
    final result = await _callInBackground(
      'KeyStoreLoginUpdate',
      jsonEncode({'token': token, 'config': changed}),
    );
    _ffiLogResult('KeyStoreLoginUpdate', result);
    return result;
  }

  /// Writes the settings of the backup [backupId]. The engine refuses a change
  /// made by another device with NOT_OWNER.
  static Future<Map<String, dynamic>> keyStoreBackupSettingsPut(
    String backupId,
    Map<String, dynamic> settings,
  ) async {
    _ffiLogCall('KeyStoreBackupSettingsPut', {'backupId': backupId});
    final result = await _callInBackground(
      'KeyStoreBackupSettingsPut',
      jsonEncode({'backupId': backupId, 'settings': settings}),
    );
    _ffiLogResult('KeyStoreBackupSettingsPut', result);
    return result;
  }

  /// Removes the settings of [backupId]. [forgetKey] also removes its access
  /// key, so only a backup whose storage data was deleted too sets it.
  static Future<Map<String, dynamic>> keyStoreBackupSettingsDelete(
    String backupId, {
    required bool forgetKey,
  }) async {
    _ffiLogCall('KeyStoreBackupSettingsDelete', {
      'backupId': backupId,
      'forgetKey': forgetKey,
    });
    final result = await _callInBackground(
      'KeyStoreBackupSettingsDelete',
      jsonEncode({'backupId': backupId, 'forgetKey': forgetKey}),
    );
    _ffiLogResult('KeyStoreBackupSettingsDelete', result);
    return result;
  }

  /// Lists the backups with settings, this device's and other devices'.
  static Future<Map<String, dynamic>> keyStoreBackupsList() async {
    _ffiLogCall('KeyStoreBackupsList', const {});
    final result = await _callInBackground('KeyStoreBackupsList', '{}');
    _ffiLogResult('KeyStoreBackupsList', result);
    return result;
  }

  /// Where another device's backup is stored: `{remote, path, thisDevice}`.
  /// Fails with BACKUP_ON_OTHER_DEVICE when that device keeps it on its disk.
  static Future<Map<String, dynamic>> keyStoreOpenBackup(
    String backupId,
  ) async {
    _ffiLogCall('KeyStoreOpenBackup', {'backupId': backupId});
    final result = await _callInBackground(
      'KeyStoreOpenBackup',
      jsonEncode({'backupId': backupId}),
    );
    _ffiLogResult('KeyStoreOpenBackup', result);
    return result;
  }

  static Future<Map<String, dynamic>> listDir(
    String snapshotID,
    String browseDir,
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneListDirByBackup', {
      'snapshotID': snapshotID,
      'dir': browseDir,
      'backupId': backupId,
    });
    final result = await compute(_runListDirInBackground, {
      'snapshotID': snapshotID,
      'browseDir': browseDir,
      'backupId': backupId,
    });
    _ffiLogResult('RcloneListDirByBackup', result, stopwatch);
    return result;
  }

  static Future<Map<String, dynamic>> extractFile(
    String snapshotID,
    String filePath,
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    _ffiLogCall('RcloneExtractFileByBackup', {
      'snapshotID': snapshotID,
      'file': filePath,
      'backupId': backupId,
    });
    try {
      final result = await compute(_runExtractFileInBackground, {
        'snapshotID': snapshotID,
        'filePath': filePath,
        'backupId': backupId,
      });
      _ffiLogResult('RcloneExtractFileByBackup', result, stopwatch);
      return result;
    } catch (e, st) {
      _ffiLogError('RcloneExtractFileByBackup', e, st);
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
      _freeFfiInput(configPtr);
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

  static Future<Map<String, dynamic>> resolveFolderSyncConflict(
    Map<String, dynamic> request,
  ) {
    return _callInBackground('SyncResolveConflict', jsonEncode(request));
  }

  /// The encrypted form of a folder pair's destination, as `{remote}`. The
  /// engine owns its key. Null when the engine does not have this call.
  static Future<Map<String, dynamic>?> folderSyncCryptRemote(
    Map<String, dynamic> request,
  ) async {
    const name = 'FolderSyncCryptRemote';
    if (debugSyncCallOverride == null && !_lib.providesSymbol(name)) {
      return null;
    }
    _ffiLogCall(name, {'pairId': request['pairId'], 'index': request['index']});
    final result = await _callInBackground(name, jsonEncode(request));
    _ffiLogResult(name, result);
    return result;
  }

  /// Reads the saved empty-side review of a pair's state dir, so a stop the
  /// app did not run itself (daemon or scheduled run) can still be confirmed
  /// (contract section 9). Answers `REVIEW_NOT_FOUND` when there is none.
  static Map<String, dynamic> loadFolderSyncReview(String stateDir) {
    return _callSyncFFI('SyncLoadReview', jsonEncode({'stateDir': stateDir}));
  }

  /// [_callSyncFFI] for exports that use the network or run a whole transfer:
  /// in a background isolate, so the UI (and progress polling) keeps running
  /// meanwhile.
  static Future<Map<String, dynamic>> _callInBackground(
    String functionName,
    String inputJson,
  ) async {
    final override = debugSyncCallOverride;
    if (override != null) return override(functionName, inputJson);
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

  /// Test seam: answers an engine call without the native library.
  @visibleForTesting
  static Map<String, dynamic> Function(String functionName, String inputJson)?
  debugSyncCallOverride;

  static Map<String, dynamic> _callSyncFFI(
    String functionName,
    String inputJson,
  ) {
    final override = debugSyncCallOverride;
    if (override != null) return override(functionName, inputJson);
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
        _freeFfiInput(inputPtr);
      }
    } catch (e, st) {
      _ffiLogError(functionName, e, st);
      return {'success': false, 'error': e.toString(), 'code': 'FFI_ERROR'};
    }
  }
}
