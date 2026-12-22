import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<String> createBisyncWorkdir(String pairId) async {
  final dir = Directory(p.join(await _root(), pairId));
  await dir.create(recursive: true);
  return dir.path;
}

Future<String> createSyncStateDir(String pairId) async {
  final root = await _root();
  // The engine's own name for this folder: every other character is "_".
  final name = pairId.replaceAll(RegExp('[^A-Za-z0-9_]'), '_');
  final dir = Directory(p.join(root, 'guard', name));
  await dir.create(recursive: true);
  // The app used to keep these files inside the pair's work folder.
  final old = Directory(p.join(root, pairId, 'guard'));
  if (await old.exists()) {
    await for (final entry in old.list()) {
      final target = p.join(dir.path, p.basename(entry.path));
      if (!await File(target).exists()) await entry.rename(target);
    }
  }
  return dir.path;
}

Future<String> _root() async => p.join(
  (await getApplicationSupportDirectory()).path,
  'folder_sync',
  'bisync',
);
