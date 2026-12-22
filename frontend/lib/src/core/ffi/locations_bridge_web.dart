import 'dart:convert';

import 'bridge_platform.dart';

/// Web has no engine for most Files calls: they report the desktop or mobile
/// app. The two calls below reach the browser build's own methods: reading a
/// file on a connection (for a download) and stopping that read.
Future<Map<String, dynamic>> invokeLocations(
  String method,
  String payload,
) async {
  switch (method) {
    case 'readFile':
      return FFIBridge.locationsReadFile(
        Map<String, dynamic>.from(jsonDecode(payload) as Map),
      );
    case 'localCopyCancel':
      return FFIBridge.cancelOperation('local-copy');
  }
  return {
    'success': false,
    'exit_code': 1,
    'error': 'Use the desktop or mobile app for file browsing.',
    'code': 'UNSUPPORTED_PLATFORM',
  };
}
