import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

const _shareFolderPrefix = 'syncter-share-';

/// A new temporary folder for plain copies that are on their way out of the
/// app. [deleteShareFolderOf] removes it.
Future<Directory> newShareFolder() async {
  await _deleteOldShareFolders();
  return Directory.systemTemp.createTemp(_shareFolderPrefix);
}

/// Removes the folder made by [newShareFolder] that holds [path].
Future<void> deleteShareFolderOf(String path) async {
  final folder = Directory(p.dirname(path));
  if (!p.basename(folder.path).startsWith(_shareFolderPrefix)) return;
  try {
    await folder.delete(recursive: true);
  } on FileSystemException catch (error) {
    debugPrint('[ShareFolder] not removed: ${error.osError?.errorCode}');
  }
}

/// An app that was closed while sharing leaves its plain copies behind.
Future<void> _deleteOldShareFolders() async {
  final yesterday = DateTime.now().subtract(const Duration(days: 1));
  try {
    await for (final entry in Directory.systemTemp.list(followLinks: false)) {
      if (entry is! Directory ||
          !p.basename(entry.path).startsWith(_shareFolderPrefix) ||
          (await entry.stat()).modified.isAfter(yesterday)) {
        continue;
      }
      await entry.delete(recursive: true);
    }
  } on FileSystemException catch (error) {
    debugPrint('[ShareFolder] sweep stopped: ${error.osError?.errorCode}');
  }
}

/// Packs the folder or file at [localPath] into a ZIP named [archiveName] and
/// returns the ZIP's path, in a folder of [newShareFolder]. Everything goes
/// from disk to disk, so a large folder does not have to fit in memory.
Future<String> zipExtractedFolder(
  String localPath, {
  required String archiveName,
}) async {
  final folder = await newShareFolder();
  final zipPath = p.join(folder.path, p.basename(archiveName));
  try {
    await Isolate.run(() => _zip(localPath, zipPath));
    return zipPath;
  } on Object {
    await deleteShareFolderOf(zipPath);
    rethrow;
  }
}

Future<void> _zip(String localPath, String zipPath) async {
  final folder = Directory(p.normalize(localPath));
  final file = File(localPath);
  if (await folder.exists()) {
    final hasFiles = await folder
        .list(recursive: true, followLinks: false)
        .any((entry) => entry is File);
    if (!hasFiles) {
      throw FileSystemException('The folder is empty.', localPath);
    }
  } else if (!await file.exists()) {
    throw FileSystemException('The folder was not extracted.', localPath);
  }
  final encoder = ZipFileEncoder()..create(zipPath);
  try {
    if (await folder.exists()) {
      await encoder.addDirectory(folder, followLinks: false);
    } else {
      await encoder.addFile(file);
    }
  } finally {
    await encoder.close();
  }
}
