// OAuth app registration constants.
// Client secrets are NOT present; all flows use PKCE S256.
// Replace placeholder values with your registered client IDs before building.
class OAuthConstants {
  OAuthConstants._();

  // ── Google Drive ────────────────────────────────────────────────────────────
  // Registration: Google Cloud Console → Credentials → Desktop app (no secret)
  // Redirect URI: restic://oauth/callback
  static const googleClientId =
      'YOUR_GOOGLE_CLIENT_ID.apps.googleusercontent.com';
  static const googleScopes =
      'https://www.googleapis.com/auth/drive.file';
  static const googleAuthEndpoint =
      'https://accounts.google.com/o/oauth2/v2/auth';
  static const googleTokenEndpoint =
      'https://oauth2.googleapis.com/token';

  // ── Microsoft OneDrive ──────────────────────────────────────────────────────
  // Registration: Azure AD → App registrations → Mobile and desktop application
  // Scopes: Files.ReadWrite offline_access User.Read
  static const oneDriveClientId = 'YOUR_AZURE_CLIENT_ID';
  static const oneDriveScopes =
      'files.readwrite offline_access user.read';
  static const oneDriveAuthEndpoint =
      'https://login.microsoftonline.com/common/oauth2/v2.0/authorize';
  static const oneDriveTokenEndpoint =
      'https://login.microsoftonline.com/common/oauth2/v2.0/token';

  // ── Cloudflare R2 ───────────────────────────────────────────────────────────
  // Cloudflare does NOT offer a public OAuth 2.0 / PKCE flow for R2 access.
  // The one-click approach uses a user-provided API token to:
  //   1. List accounts   GET  /client/v4/accounts
  //   2. List buckets    GET  /client/v4/accounts/{id}/r2/buckets
  //   3. Get temp creds  POST /client/v4/accounts/{id}/storage/r2/temporary_credentials
  //      → { access_key_id, secret_access_key, session_token, expiration }
  // For permanent rclone S3 credentials derived from an API token:
  //      accessKeyId     = token.id
  //      secretAccessKey = SHA-256(token.value)   (both from the create-token response)
  static const cloudflareApiBase = 'https://api.cloudflare.com/client/v4';

  // ── Shared ──────────────────────────────────────────────────────────────────
  static const redirectUri = 'restic://oauth/callback';
}
