Future<String> zipExtractedFolder(
  String localPath, {
  required String archiveName,
}) {
  throw UnsupportedError('Folder archives are only available on native.');
}

Future<void> deleteShareFolderOf(String path) async {}
