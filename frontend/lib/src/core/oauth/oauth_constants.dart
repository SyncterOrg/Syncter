// Shared OAuth-related constants used by the frontend.
// Provider client IDs and secrets are intentionally not compiled into the app.
// One-click OAuth is owned by the sync backend, and custom app credentials are
// supplied by the user after login and then stored locally / mirrored securely.
class OAuthConstants {
  OAuthConstants._();

  // ── Shared ───────────────────────────────────────────────────────────────
  static const nativeRedirectUri = 'syncter://oauth/callback';
  static const localhostCallbackHost = 'localhost';
  static const localhostCallbackPath = '/oauth/callback';

  /// Loopback ports registered in each provider's OAuth app console.
  ///
  /// Google matches the redirect URI, including the port, exactly, so it must
  /// bind one of the registered ports. Dropbox accepts any localhost port as
  /// long as the callback path matches; the explicit ports are preferred for
  /// consistency but a fallback port is allowed. OneDrive ignores the port for
  /// loopback redirects, so it is intentionally absent and any port will do.
  static const Map<String, List<int>> loopbackPorts = <String, List<int>>{
    'google': <int>[8080, 18080],
    'dropbox': <int>[17000, 17001, 17002],
  };

  static List<int> loopbackPortsForProvider(String provider) {
    return loopbackPorts[provider] ?? const <int>[];
  }

  /// Only Google requires the callback to use one of [loopbackPorts].
  static bool requiresRegisteredLoopbackPort(String provider) {
    return provider == 'google';
  }

  /// A clean web redirect URI: current origin and path, without query/fragment.
  ///
  /// `Uri.base.replace(queryParameters: {}, fragment: '')` keeps a trailing
  /// `?` and `#`, which OAuth providers reject.
  static String webRedirectUriFrom(Uri base) {
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: base.path.isEmpty ? '/' : base.path,
    ).toString();
  }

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
