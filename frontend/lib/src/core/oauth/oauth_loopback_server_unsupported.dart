abstract class OAuthLoopbackServer {
  int get port;

  Future<void> close();
}

typedef OAuthLoopbackCallback = Future<void> Function(Uri uri);

Future<OAuthLoopbackServer> startOAuthLoopbackServer({
  required String callbackPath,
  required OAuthLoopbackCallback onCallback,
}) {
  throw UnsupportedError(
    'Loopback OAuth callbacks are not available on this platform.',
  );
}
