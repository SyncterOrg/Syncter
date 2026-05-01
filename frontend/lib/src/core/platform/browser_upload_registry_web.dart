// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:html' as html;
import 'dart:js' as js;
import 'dart:typed_data';

final Map<String, html.File> _browserUploadFiles = <String, html.File>{};
int _browserUploadFileSequence = 0;

String registerBrowserUploadFile(Object file) {
  if (file is! html.File) {
    throw ArgumentError.value(file, 'file', 'Expected a browser File object.');
  }

  _browserUploadFileSequence++;
  final token =
      'browser-file-${DateTime.now().microsecondsSinceEpoch}-$_browserUploadFileSequence';
  _browserUploadFiles[token] = file;
  _browserUploadBridge?.callMethod('register', [token, file]);
  return token;
}

Future<Uint8List> readBrowserUploadChunk(
  String token, {
  required int offset,
  required int length,
}) async {
  final file = _browserUploadFiles[token];
  if (file == null) {
    throw StateError('Selected browser file is no longer available.');
  }

  if (offset < 0 || length < 0) {
    throw ArgumentError('Chunk offset and length must be non-negative.');
  }
  if (length == 0 || offset >= file.size) {
    return Uint8List(0);
  }

  final end = (offset + length) > file.size ? file.size : offset + length;
  return _readBlobBytes(file.slice(offset, end));
}

void releaseBrowserUploadFiles(Iterable<String> tokens) {
  final normalizedTokens = <String>[];
  for (final token in tokens) {
    final normalized = token.trim();
    if (normalized.isEmpty) {
      continue;
    }
    _browserUploadFiles.remove(normalized);
    normalizedTokens.add(normalized);
  }

  if (normalizedTokens.isEmpty) {
    return;
  }

  _browserUploadBridge?.callMethod('releaseMany', [
    js.JsArray.from(normalizedTokens),
  ]);
}

void pinBrowserUploadSession(String sessionId, Iterable<String> tokens) {
  final normalizedSessionId = sessionId.trim();
  if (normalizedSessionId.isEmpty) {
    return;
  }

  final normalizedTokens = <String>[];
  for (final token in tokens) {
    final normalized = token.trim();
    if (normalized.isEmpty) {
      continue;
    }
    normalizedTokens.add(normalized);
  }

  if (normalizedTokens.isEmpty) {
    return;
  }

  _browserUploadBridge?.callMethod('pinSession', [
    normalizedSessionId,
    js.JsArray.from(normalizedTokens),
  ]);
}

void releaseBrowserUploadSession(String sessionId) {
  final normalizedSessionId = sessionId.trim();
  if (normalizedSessionId.isEmpty) {
    return;
  }

  _browserUploadBridge?.callMethod('releaseSession', [normalizedSessionId]);
}

js.JsObject? get _browserUploadBridge {
  final bridge = js.context['syncterBrowserUploads'];
  return bridge is js.JsObject ? bridge : null;
}

Future<Uint8List> _readBlobBytes(html.Blob blob) async {
  final reader = html.FileReader();
  final completer = Completer<Uint8List>();

  late final StreamSubscription<html.ProgressEvent> loadSubscription;
  late final StreamSubscription<html.Event> errorSubscription;

  loadSubscription = reader.onLoad.listen((_) {
    if (completer.isCompleted) {
      return;
    }

    final result = reader.result;
    if (result is ByteBuffer) {
      completer.complete(Uint8List.fromList(Uint8List.view(result)));
      return;
    }
    if (result is Uint8List) {
      completer.complete(Uint8List.fromList(result));
      return;
    }
    if (result is List<int>) {
      completer.complete(Uint8List.fromList(result));
      return;
    }

    completer.completeError(
      StateError('Browser file reader returned an unsupported payload.'),
    );
  });

  errorSubscription = reader.onError.listen((_) {
    if (!completer.isCompleted) {
      completer.completeError(
        StateError('Failed to read a browser upload chunk.'),
      );
    }
  });

  reader.readAsArrayBuffer(blob);

  try {
    return await completer.future;
  } finally {
    await loadSubscription.cancel();
    await errorSubscription.cancel();
  }
}
