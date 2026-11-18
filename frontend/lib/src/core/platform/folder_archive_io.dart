import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

Future<Uint8List> zipExtractedFolder(
  String localPath, {
  required String archiveName,
}) {
  return Isolate.run(() => _zipExtractedFolder(localPath));
}

Future<Uint8List> _zipExtractedFolder(String localPath) async {
  final root = Directory(localPath);
  if (!await root.exists()) {
    final file = File(localPath);
    if (!await file.exists()) {
      throw FileSystemException('The folder was not extracted.', localPath);
    }
    final bytes = await file.readAsBytes();
    final archive = Archive()
      ..addFile(ArchiveFile(p.basename(localPath), bytes.length, bytes));
    return _encode(archive);
  }

  final prefix = p.basename(p.normalize(localPath));
  final archive = Archive();
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final relative = p.relative(entity.path, from: root.path);
    final name = p.join(prefix, relative).replaceAll('\\', '/');
    final bytes = await entity.readAsBytes();
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }
  if (archive.isEmpty) {
    throw FileSystemException('The folder is empty.', localPath);
  }
  return _encode(archive);
}

Uint8List _encode(Archive archive) {
  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}
