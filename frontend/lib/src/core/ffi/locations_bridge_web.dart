/// Web has no engine for the Files calls: they report the desktop or mobile
/// app.
Future<Map<String, dynamic>> invokeLocations(
  String method,
  String payload,
) async => {
  'success': false,
  'exit_code': 1,
  'error': 'Use the desktop or mobile app for file browsing.',
  'code': 'UNSUPPORTED_PLATFORM',
};
