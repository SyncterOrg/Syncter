bool get supportsBrowserRestoreDirectories => false;

Future<({String token, String label})?> pickBrowserRestoreDirectory() async {
  throw UnsupportedError(
    'Browser restore directories are only available in the web build.',
  );
}

void releaseBrowserRestoreDirectory(String token) {}
