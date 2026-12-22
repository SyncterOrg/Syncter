import 'dart:convert';

import 'scheduler_ffi.dart';

/// The browser keeps the Dart scheduler; the Go scheduler service does not
/// exist there. Every export reports `UNSUPPORTED_PLATFORM`.
class WebSchedulerFfi implements SchedulerFfi {
  @override
  String invoke(String export, String? inputJson) => jsonEncode({
    'success': false,
    'exit_code': 1,
    'error': 'Background scheduling is not available in the browser.',
    'code': 'UNSUPPORTED_PLATFORM',
  });
}

SchedulerFfi createSchedulerFfi() => WebSchedulerFfi();
