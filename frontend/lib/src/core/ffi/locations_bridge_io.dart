import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'bridge.dart' show loadLibrary;

typedef _NoArgNative = Pointer<Utf8> Function();
typedef _NoArg = Pointer<Utf8> Function();
typedef _StrArgNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _StrArg = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _Free = void Function(Pointer<Utf8>);

/// Exports that take one JSON (or raw ID) string argument, by short name.
const _strArgSymbols = <String, String>{
  'connectionId': 'LocationsConnectionID',
  'resolve': 'LocationsResolve',
  'listStart': 'LocationsListStart',
  'listNext': 'LocationsListNext',
  'listCancel': 'LocationsListCancel',
  'addLocal': 'LocationsAddLocal',
  'removeLocal': 'LocationsRemoveLocal',
  'newFolder': 'FilesNewFolder',
  'rename': 'FilesRename',
  'delete': 'FilesDelete',
  'transfersAdd': 'TransfersAdd',
  'transfersAnswer': 'TransfersAnswer',
  'transfersPause': 'TransfersPause',
  'transfersResume': 'TransfersResume',
  'transfersRetry': 'TransfersRetry',
  'transfersCancel': 'TransfersCancel',
  'transfersAddUpload': 'TransfersAddUpload',
  'transfersAddDownload': 'TransfersAddDownload',
  'localCopy': 'LocationsLocalCopy',
  'localCopyCancel': 'LocationsLocalCopyCancel',
  'backupToken': 'LocationsBackupToken',
  'liveItem': 'LocationsLiveItem',
  'versions': 'FilesVersions',
  'versionsCancel': 'FilesVersionsCancel',
  'transfersAddRestore': 'TransfersAddRestore',
  'transfersAddSync': 'TransfersAddSync',
  'pin': 'FilesPin',
  'unpin': 'FilesUnpin',
  'setPinLimit': 'FilesSetPinLimit',
  'search': 'FilesSearch',
  'indexOn': 'FilesIndexOn',
  'indexOff': 'FilesIndexOff',
  'indexRebuild': 'FilesIndexRebuild',
  'indexCancel': 'FilesIndexCancel',
  'forget': 'FilesForget',
};

/// Exports that take no argument, by short name.
const _noArgSymbols = <String, String>{
  'list': 'LocationsList',
  'transfersList': 'TransfersList',
  'transfersPauseAll': 'TransfersPauseAll',
  'transfersResumeAll': 'TransfersResumeAll',
  'transfersClearFinished': 'TransfersClearFinished',
  'transfersStart': 'TransfersStart',
  'transfersStop': 'TransfersStop',
  'versionsProgress': 'FilesVersionsProgress',
  'pins': 'FilesPins',
  'indexPlaces': 'FilesIndexPlaces',
};

/// Runs one Locations or Files or Transfers export and returns its JSON
/// envelope.
///
/// Runs on a background isolate: a `LocationsListNext` call can block for up
/// to 100 ms, which must not stall the UI.
Future<Map<String, dynamic>> invokeLocations(String method, String payload) {
  return Isolate.run(() => _invokeSync(method, payload));
}

Map<String, dynamic> _invokeSync(String method, String payload) {
  final lib = loadLibrary();
  final Pointer<Utf8> result;
  final noArg = _noArgSymbols[method];
  if (noArg != null) {
    result = lib.lookupFunction<_NoArgNative, _NoArg>(noArg)();
  } else {
    final symbol = _strArgSymbols[method];
    if (symbol == null) {
      return {'success': false, 'code': 'INVALID_INPUT', 'error': 'unknown'};
    }
    final arg = payload.toNativeUtf8();
    try {
      result = lib.lookupFunction<_StrArgNative, _StrArg>(symbol)(arg);
    } finally {
      malloc.free(arg);
    }
  }
  try {
    return jsonDecode(result.toDartString()) as Map<String, dynamic>;
  } finally {
    _releaseString(lib, result);
  }
}

/// Frees the C string the Go side allocated. A library built without
/// `FreeCString` keeps the old (leaky) behaviour instead of failing.
void _releaseString(DynamicLibrary lib, Pointer<Utf8> ptr) {
  if (ptr == nullptr) return;
  try {
    lib.lookupFunction<_FreeNative, _Free>('FreeCString')(ptr);
  } on ArgumentError {
    // Older library: nothing to release through.
  }
}
