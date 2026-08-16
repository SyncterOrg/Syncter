// Shared OAuth-related constants used by the frontend.
// Provider client IDs and secrets are intentionally not compiled into the app.
// One-click OAuth is owned by the sync backend, and custom app credentials are
// supplied by the user after login and then stored locally / mirrored securely.
class OAuthConstants {
  OAuthConstants._();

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

  // ── Shared ───────────────────────────────────────────────────────────────
  static const nativeRedirectUri = 'syncter://oauth/callback';
  static const localhostCallbackHost = 'localhost';
  static const localhostCallbackPath = '/oauth/callback';

  /// Production web callback base. The embedded/standalone web build uses
  /// `Uri.base` (the page it is served from) as its OAuth redirect URI, so the
  /// registered redirect URI in each provider console must match the deployed
  /// origin — e.g. `https://api.syncter.com/` for the api.syncter.com deploy.
  static const productionWebOrigin = 'https://api.syncter.com';

  static bool isNativeCallback(Uri uri) {
    final expected = Uri.parse(nativeRedirectUri);
    return uri.scheme == expected.scheme &&
        uri.host == expected.host &&
        uri.path == expected.path;
  }
}
