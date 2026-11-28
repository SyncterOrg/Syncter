import 'dart:io';

/// The user's real home folder, or null when the platform has none.
///
/// Inside the macOS sandbox `HOME` points at the app container
/// (`~/Library/Containers/<bundle id>/Data`), so the container suffix is
/// stripped to reach the folders people mean by "Documents" or "Desktop".
String? userHomeDirectory() {
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'];
  if (home == null || home.isEmpty) return null;
  final container = home.indexOf('/Library/Containers/');
  return container > 0 ? home.substring(0, container) : home;
}
