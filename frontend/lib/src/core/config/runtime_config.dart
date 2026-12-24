abstract final class RuntimeConfig {
  /// The server for a device that names no other one: the hosted server, unless
  /// a build says otherwise. Pass `--dart-define=SYNC_SERVER_URL=...` to develop
  /// against a server of your own.
  static const syncServerUrl = String.fromEnvironment(
    'SYNC_SERVER_URL',
    defaultValue: 'https://api.syncter.com',
  );

  static const googleDriveApiBase = String.fromEnvironment(
    'GOOGLE_DRIVE_API_BASE_URL',
    defaultValue: 'https://www.googleapis.com/drive/v3',
  );

  static const oneDriveApiBase = String.fromEnvironment(
    'ONEDRIVE_API_BASE_URL',
    defaultValue: 'https://graph.microsoft.com/v1.0',
  );

  static const dropboxApiBase = String.fromEnvironment(
    'DROPBOX_API_BASE_URL',
    defaultValue: 'https://api.dropboxapi.com/2',
  );
}
