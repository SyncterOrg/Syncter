import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'bridge.dart' show loadLibrary;

typedef _DriveNative = Pointer<Utf8> Function();
typedef _Drive = Pointer<Utf8> Function();
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _Free = void Function(Pointer<Utf8>);
typedef _DriveRenameNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _DriveRename = Pointer<Utf8> Function(Pointer<Utf8>);

/// Drive exports by short name. All take no argument.
const _driveSymbols = <String, String>{
  'status': 'DriveStatus',
  'start': 'DriveStart',
  'stop': 'DriveStop',
  'mount': 'DriveMount',
  'windowsLimit': 'DriveWindowsLimit',
  'windowsLimitFix': 'DriveWindowsLimitFix',
};

/// Runs one drive export and returns its JSON envelope.
///
/// Runs on a background isolate: a mount or the Windows fix can take seconds.
/// The envelope of `mount` may carry the drive's password (Linux desktops
/// other than GNOME and KDE); callers must not log it.
Future<Map<String, dynamic>> invokeDrive(String method) {
  return Isolate.run(() => _invokeDriveSync(method));
}

Map<String, dynamic> _invokeDriveSync(String method) {
  final symbol = _driveSymbols[method];
  if (symbol == null) {
    return {'success': false, 'code': 'INVALID_INPUT', 'error': 'unknown'};
  }
  final lib = loadLibrary();
  final _Drive call;
  try {
    call = lib.lookupFunction<_DriveNative, _Drive>(symbol);
  } on ArgumentError {
    // Library built before the drive exports existed.
    return {
      'success': false,
      'code': 'MOUNT_UNSUPPORTED',
      'error': 'drive not in this build',
    };
  }
  final result = call();
  try {
    return jsonDecode(result.toDartString()) as Map<String, dynamic>;
  } finally {
    _releaseString(lib, result);
  }
}

/// Saves the drive name through `DriveRename`. Runs on a background isolate,
/// like [invokeDrive].
Future<Map<String, dynamic>> invokeDriveRename(String name) {
  return Isolate.run(() => _invokeDriveRenameSync(name));
}

Map<String, dynamic> _invokeDriveRenameSync(String name) {
  final lib = loadLibrary();
  final _DriveRename call;
  try {
    call = lib.lookupFunction<_DriveRenameNative, _DriveRename>('DriveRename');
  } on ArgumentError {
    // Library built before the rename export existed.
    return {'success': false, 'code': 'RENAME_UNSUPPORTED', 'error': 'unknown'};
  }
  final input = jsonEncode({'name': name}).toNativeUtf8();
  final Pointer<Utf8> result;
  try {
    result = call(input);
  } finally {
    malloc.free(input);
  }
  try {
    return jsonDecode(result.toDartString()) as Map<String, dynamic>;
  } finally {
    _releaseString(lib, result);
  }
}

/// Frees the C string the Go side allocated.
void _releaseString(DynamicLibrary lib, Pointer<Utf8> ptr) {
  if (ptr == nullptr) return;
  try {
    lib.lookupFunction<_FreeNative, _Free>('FreeCString')(ptr);
  } on ArgumentError {
    // Older library: nothing to release through.
  }
}
