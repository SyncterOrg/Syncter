import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<String> createBisyncWorkdir(String pairId) async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory(p.join(support.path, 'folder_sync', 'bisync', pairId));
  await dir.create(recursive: true);
  return dir.path;
}
