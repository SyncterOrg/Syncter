import 'package:web/web.dart' as web;

void clearBrowserAuthQuery() {
  final uri = Uri.base;
  if (!uri.queryParameters.containsKey('token') &&
      !uri.queryParameters.containsKey('error')) {
    return;
  }
  final cleaned = uri.replace(
    queryParameters: Map.of(uri.queryParameters)
      ..remove('token')
      ..remove('user_id')
      ..remove('email')
      ..remove('error'),
  );
  web.window.history.replaceState(null, '', cleaned.toString());
}
