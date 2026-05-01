import 'dart:typed_data';

String registerBrowserUploadFile(Object file) {
  throw UnsupportedError(
    'Browser upload files are only available in the web build.',
  );
}

Future<Uint8List> readBrowserUploadChunk(
  String token, {
  required int offset,
  required int length,
}) {
  throw UnsupportedError(
    'Browser upload chunks are only available in the web build.',
  );
}

void releaseBrowserUploadFiles(Iterable<String> tokens) {}

void pinBrowserUploadSession(String sessionId, Iterable<String> tokens) {}

void releaseBrowserUploadSession(String sessionId) {}
