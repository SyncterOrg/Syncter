import 'dart:convert' show utf8;
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import 'bridge.dart' show loadLibrary;
import 'scheduler_ffi.dart';

typedef _SchedulerCallNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _SchedulerCall = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _FreeCStringNative = Void Function(Pointer<Utf8>);
typedef _FreeCString = void Function(Pointer<Utf8>);

DynamicLibrary? _cachedLibrary;
final Map<String, _SchedulerCall> _functionCache = {};
_FreeCString? _freeCString;
bool _freeCStringResolved = false;

DynamicLibrary _library() => _cachedLibrary ??= loadLibrary();

void _releaseFfiString(Pointer<Utf8> ptr) {
  if (ptr == nullptr) return;
  if (!_freeCStringResolved) {
    _freeCStringResolved = true;
    try {
      _freeCString = _library()
          .lookup<NativeFunction<_FreeCStringNative>>('FreeCString')
          .asFunction<_FreeCString>();
    } on ArgumentError {
      _freeCString = null;
      debugPrint('[SchedulerFFI] FreeCString export is missing');
    }
  }
  _freeCString?.call(ptr);
}

_SchedulerCall _lookupExport(String export) {
  final cached = _functionCache[export];
  if (cached != null) return cached;
  final fn = _library()
      .lookup<NativeFunction<_SchedulerCallNative>>(export)
      .asFunction<_SchedulerCall>();
  _functionCache[export] = fn;
  return fn;
}

/// Runs one scheduler export and releases both native strings exactly once.
@visibleForTesting
String invokeSchedulerExport({
  required String export,
  required String? inputJson,
  required Pointer<Utf8> Function(Pointer<Utf8>) call,
  required void Function(Pointer<Utf8>) releaseString,
}) {
  Pointer<Utf8> inputPtr = nullptr;
  var inputLength = 0;
  if (inputJson != null) {
    inputPtr = inputJson.toNativeUtf8();
    inputLength = utf8.encode(inputJson).length + 1;
  }
  void wipeInput() {
    if (inputPtr == nullptr || inputLength == 0) return;
    inputPtr
        .cast<Uint8>()
        .asTypedList(inputLength)
        .fillRange(0, inputLength, 0);
  }

  try {
    final response = call(inputPtr);
    // The input of SetVault carries the vault key; wipe it before any other
    // allocation can reuse the bytes.
    wipeInput();
    if (response == nullptr) {
      throw StateError('$export returned a null response');
    }
    try {
      return response.toDartString();
    } finally {
      releaseString(response);
    }
  } finally {
    wipeInput();
    if (inputPtr != nullptr) malloc.free(inputPtr);
  }
}

class NativeSchedulerFfi implements BackgroundSchedulerFfi {
  @override
  String invoke(String export, String? inputJson) {
    return invokeSchedulerExport(
      export: export,
      inputJson: inputJson,
      call: _lookupExport(export),
      releaseString: _releaseFfiString,
    );
  }

  @override
  Future<String> invokeInBackground(String export, String? inputJson) =>
      Isolate.run(() => NativeSchedulerFfi().invoke(export, inputJson));
}

SchedulerFfi createSchedulerFfi() => NativeSchedulerFfi();
