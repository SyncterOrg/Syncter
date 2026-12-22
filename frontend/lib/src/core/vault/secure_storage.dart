import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'file_secure_storage.dart';

/// True where Syncter keeps its secure values in the private file instead of
/// the system keyring: Linux only, and never on the web.
bool get privateFileSecureStorage => !kIsWeb && Platform.isLinux;

/// Builds the secure storage every store keeps its secrets in.
///
/// On Linux Syncter never touches the system keyring — no read, write,
/// delete or probe, at start or later — so the private file answers every
/// call. Everywhere else the platform keyring answers, with the caller's own
/// [keyring] options (the background key needs them) or the plugin defaults,
/// so other platforms and the web behave exactly as before: same options,
/// same exceptions. [keyring], [file] and [restrictToOwner] are seams for
/// tests; nothing else changes the result.
FlutterSecureStorage createSecureStorage({
  FlutterSecureStorage? keyring,
  Future<File> Function()? file,
  bool? linux,
  Future<void> Function(String path)? restrictToOwner,
}) {
  if (linux ?? privateFileSecureStorage) {
    return FileSecureStorage(file: file, restrictToOwner: restrictToOwner);
  }
  return keyring ?? const FlutterSecureStorage();
}
