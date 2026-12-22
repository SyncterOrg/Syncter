import 'dart:typed_data';

/// Native builds download into a picked folder, never through the browser.
Future<void> saveBytesInBrowser(String name, Uint8List bytes) {
  throw UnsupportedError('browser downloads exist on web only');
}
