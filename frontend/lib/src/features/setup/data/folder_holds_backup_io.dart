import 'dart:io';

/// Whether [path] already holds a restic repository. Every repository has a
/// `config` file and a `keys` folder at its root.
Future<bool> folderHoldsBackup(String path) async {
  return await File('$path/config').exists() &&
      await Directory('$path/keys').exists();
}
