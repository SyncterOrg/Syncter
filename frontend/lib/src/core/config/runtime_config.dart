abstract final class RuntimeConfig {
  /// Compile-time override used by packaged variants and target-backed tests.
  /// The production default is unchanged when no dart-define is supplied.
  static const syncServerUrl = String.fromEnvironment(
    'SYNC_SERVER_URL',
    defaultValue: 'http://localhost:8080',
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

  static const cloudflareApiBase = String.fromEnvironment(
    'CLOUDFLARE_API_BASE_URL',
    defaultValue: 'https://api.cloudflare.com/client/v4',
  );
}
