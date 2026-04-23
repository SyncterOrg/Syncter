import 'package:flutter_dotenv/flutter_dotenv.dart';

// OAuth app registration constants.
// Browser-based flows use PKCE S256.
// Load provider credentials from the local .env file so this file is safe to commit.
class OAuthConstants {
  OAuthConstants._();

    static String _env(String key, String fallback) {
        final value = dotenv.maybeGet(key)?.trim();
        if (value == null || value.isEmpty) {
            return fallback;
        }
        return value;
    }

  // ── Google Drive ────────────────────────────────────────────────────────────
  // Registration: Google Cloud Console → Credentials → Desktop app (no secret)
  // Redirect URI: loopback http://127.0.0.1:<port>/oauth/callback
  //
  // Required scopes:
  //   • drive           — full Drive access; needed to:
  //                         a) list folders anywhere in the user's Drive
  //                         b) let rclone create & read/write the repo folder
  //   • drive.readonly  — NOT sufficient (can't create/write)
  //   • drive.file      — NOT sufficient (only files THIS app created;
  //                        cannot list existing user folders)
  static String get googleClientId =>
      _env('GOOGLE_CLIENT_ID', 'YOUR_GOOGLE_CLIENT_ID');
  static String get googleClientSecret =>
      _env('GOOGLE_CLIENT_SECRET', 'YOUR_GOOGLE_CLIENT_SECRET');
  static const googleScopes =
      'https://www.googleapis.com/auth/drive';
  static const googleAuthEndpoint =
      'https://accounts.google.com/o/oauth2/v2/auth';
  static const googleTokenEndpoint =
      'https://oauth2.googleapis.com/token';

  // ── Microsoft OneDrive ──────────────────────────────────────────────────────
  // Registration: Azure AD → App registrations → Mobile and desktop application
  //
  // Required scopes:
  //   • Files.ReadWrite     — read/write files & folders (listing children
  //                           of any folder is included in this scope)
  //   • offline_access      — refresh token so rclone can reconnect
  //   • User.Read           — read basic profile to get the drive ID
  //
  // No extra scope is needed beyond these three to list folders.
  static String get oneDriveClientId =>
      _env('ONEDRIVE_CLIENT_ID', 'YOUR_AZURE_CLIENT_ID');
  static const oneDriveScopes =
      'Files.ReadWrite offline_access User.Read';
  static const oneDriveAuthEndpoint =
      'https://login.microsoftonline.com/common/oauth2/v2.0/authorize';
  static const oneDriveTokenEndpoint =
      'https://login.microsoftonline.com/common/oauth2/v2.0/token';

  // ── Dropbox ────────────────────────────────────────────────────────────────
  // Registration: Dropbox App Console → OAuth 2 → add the loopback redirect
  // URI you'll use during development and production.
  static String get dropboxClientId =>
      _env('DROPBOX_CLIENT_ID', 'YOUR_DROPBOX_APP_KEY');
  static String get dropboxClientSecret =>
      _env('DROPBOX_CLIENT_SECRET', '');
  static const dropboxScopes =
      'account_info.read files.metadata.read files.metadata.write '
      'files.content.read files.content.write sharing.read sharing.write';
  static const dropboxAuthEndpoint = 'https://www.dropbox.com/oauth2/authorize';
  static const dropboxTokenEndpoint = 'https://api.dropboxapi.com/oauth2/token';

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
    static const nativeRedirectUri = 'restic://oauth/callback';
    static const localhostCallbackHost = 'localhost';
    static const localhostCallbackPath = '/oauth/callback';
}
