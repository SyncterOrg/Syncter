import 'dart:io';
import 'dart:typed_data';

/// Reads an extracted image with a hard cap so a huge original cannot stall
/// the file list. The caller falls back to the type preview on null.
Future<Uint8List?> loadThumbnailBytes(String path) async {
  try {
    final file = File(path);
    if (!await file.exists()) return null;
    final length = await file.length();
    if (length <= 0 || length > 8 * 1024 * 1024) return null;
    return await file.readAsBytes();
  } on Object {
    return null;
  }
}
