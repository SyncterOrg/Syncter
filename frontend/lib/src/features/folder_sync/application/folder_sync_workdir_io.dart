import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<String> createBisyncWorkdir(String pairId) async {
  final dir = Directory(p.join(await _root(), pairId));
  await dir.create(recursive: true);
  return dir.path;
}

Future<String> createSyncStateDir(String pairId) async {
  // The engine's own name for this folder: every other character is "_".
  final name = pairId.replaceAll(RegExp('[^A-Za-z0-9_]'), '_');
  final dir = Directory(p.join(await _root(), 'guard', name));
  await dir.create(recursive: true);
  return dir.path;
}

Future<String> _root() async => p.join(
  (await getApplicationSupportDirectory()).path,
  'folder_sync',
  'bisync',
);
