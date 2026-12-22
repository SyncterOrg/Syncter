import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'folder_archive_io.dart';

final _downloadFolderName = RegExp(r'^Syncter download \d+$');

/// The folder one download writes into, inside the folder the person picked.
/// The files move up when all of them are there, so a download that is paused
/// or stopped leaves no half-written file among the person's own.
String newDownloadFolder(String pickedFolder) => p.join(
  pickedFolder,
  'Syncter download ${DateTime.now().millisecondsSinceEpoch}',
);

bool isDownloadFolder(String path) =>
    _downloadFolderName.hasMatch(p.basename(path));

/// Moves the files of a finished download into the folder around it. A file
/// that is there already stays; the new one gets a number.
Future<void> finishDownloadFolder(String folder) async {
  await _moveFiles(Directory(folder), Directory(p.dirname(folder)));
  await discardDownloadFolder(folder);
}

/// Removes what a stopped download left. Does nothing to other folders.
Future<void> discardDownloadFolder(String folder) async {
  if (!isDownloadFolder(folder)) return;
  await _delete(Directory(folder));
}

final _engineFolderName = RegExp(r'^(restic-)?selection-');

/// Removes the temporary folder the engine made for a selection that named no
/// folder of its own. Does nothing to other folders.
Future<void> discardExtractedFolder(String folder) async {
  if (!_engineFolderName.hasMatch(p.basename(folder))) return;
  await _delete(Directory(folder));
}

/// Offers the files the engine left in [folder], its own temporary folder, in
/// the system's save dialog: one file as it is, more as a ZIP. False when the
/// person closed the dialog. [folder] is removed in any case.
Future<bool> saveDownloadWithDialog(
  String folder, {
  Future<Uri?> Function(String name, Uint8List bytes) save = _saveDialog,
}) async {
  String? shared;
  try {
    var files = (await _entriesIn(Directory(folder)))
        .whereType<File>()
        .toList();
    if (files.isEmpty) {
      throw FileSystemException('The download is empty.', folder);
    }
    if (files.length > 1) {
      shared = p.join((await newShareFolder()).path, 'Syncter files');
      final flat = await Directory(shared).create();
      await _moveFiles(Directory(folder), flat);
      final zip = await zipExtractedFolder(
        flat.path,
        archiveName: 'Syncter files.zip',
      );
      files = [File(zip)];
    }
    final file = files.single;
    try {
      final saved = await save(p.basename(file.path), await file.readAsBytes());
      return saved != null;
    } finally {
      await deleteShareFolderOf(file.path);
    }
  } finally {
    if (shared != null) await deleteShareFolderOf(shared);
    await discardExtractedFolder(folder);
  }
}

Future<Uri?> _saveDialog(String name, Uint8List bytes) =>
    FilePicker.saveFile(fileName: name, bytes: bytes);

Future<List<FileSystemEntity>> _entriesIn(Directory folder) => folder
    .list(recursive: true, followLinks: false)
    .where((entry) => entry is! Directory)
    .toList();

Future<void> _moveFiles(Directory from, Directory to) async {
  for (final entry in await _entriesIn(from)) {
    final target = await _freePath(to.path, p.basename(entry.path));
    try {
      await entry.rename(target);
    } on FileSystemException {
      // A folder that was read-only in the backup, or another disk.
      if (entry is! File) rethrow;
      await entry.copy(target);
    }
  }
}

/// [name] in [folder], or "name (2).ext" and so on when it is taken.
Future<String> _freePath(String folder, String name) async {
  final stem = p.basenameWithoutExtension(name);
  final extension = p.extension(name);
  var path = p.join(folder, name);
  for (var n = 2; ; n++) {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return path;
    path = p.join(folder, '$stem ($n)$extension');
  }
}

Future<void> _delete(Directory folder) async {
  try {
    await folder.delete(recursive: true);
  } on FileSystemException catch (error) {
    debugPrint('[Download] folder not removed: ${error.osError?.errorCode}');
  }
}
