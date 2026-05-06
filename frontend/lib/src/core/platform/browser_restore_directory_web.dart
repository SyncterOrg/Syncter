// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('globalThis')
external JSObject get _globalThis;

int _browserRestoreDirectorySequence = 0;

bool get supportsBrowserRestoreDirectories =>
    _globalThis.has('showDirectoryPicker');

Future<({String token, String label})?> pickBrowserRestoreDirectory() async {
  if (!supportsBrowserRestoreDirectories) {
    return null;
  }

  try {
    final handle = await _globalThis
        .callMethodVarArgs<JSPromise<JSAny?>>('showDirectoryPicker'.toJS)
        .toDart;
    if (handle == null) {
      return null;
    }

    final token =
        'browser-restore-dir-${DateTime.now().microsecondsSinceEpoch}-${++_browserRestoreDirectorySequence}';
    final directoryHandle = handle as JSObject;
    _ensureRestoreDirectoryRegistry()[token] = directoryHandle;
    return (token: token, label: _restoreDirectoryLabel(directoryHandle));
  } catch (error) {
    if (_isPickerCancellation(error)) {
      return null;
    }
    rethrow;
  }
}

void releaseBrowserRestoreDirectory(String token) {
  final normalized = token.trim();
  if (normalized.isEmpty) {
    return;
  }
  if (!_globalThis.has('syncterBrowserRestoreDirectories')) {
    return;
  }

  final registry = _globalThis['syncterBrowserRestoreDirectories'];
  if (registry == null) {
    return;
  }

  (registry as JSObject)[normalized] = null;
}

JSObject _ensureRestoreDirectoryRegistry() {
  final existing = _globalThis['syncterBrowserRestoreDirectories'];
  if (existing != null) {
    return existing as JSObject;
  }

  final registry = JSObject();
  _globalThis['syncterBrowserRestoreDirectories'] = registry;
  return registry;
}

String _restoreDirectoryLabel(JSObject handle) {
  final rawName = handle['name'];
  if (rawName != null) {
    final label = (rawName as JSString).toDart.trim();
    if (label.isNotEmpty) {
      return label;
    }
  }
  return 'Selected folder';
}

bool _isPickerCancellation(Object error) {
  final message = error.toString();
  return message.contains('AbortError') ||
      message.contains('The user aborted a request') ||
      message.contains('cancel');
}
