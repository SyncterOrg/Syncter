import 'dart:typed_data';

Future<Uint8List> zipExtractedFolder(
  String localPath, {
  required String archiveName,
}) {
  throw UnsupportedError('Folder archives are only available on native.');
}
