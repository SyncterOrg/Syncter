/// The web build has no drive: the Settings row is hidden there.
Future<Map<String, dynamic>> invokeDrive(String method) async {
  return {
    'success': false,
    'exit_code': 1,
    'error': 'The drive runs in the desktop app.',
    'code': 'UNSUPPORTED_PLATFORM',
  };
}

/// The web build has no drive, so no drive name either.
Future<Map<String, dynamic>> invokeDriveRename(String name) => invokeDrive('');
