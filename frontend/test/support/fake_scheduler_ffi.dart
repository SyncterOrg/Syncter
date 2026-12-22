import 'dart:convert';

import 'package:syncter/src/core/ffi/scheduler_ffi.dart';

class SchedulerCallRecord {
  const SchedulerCallRecord(this.export, this.input);

  final String export;
  final String? input;
}

String schedulerOk(Map<String, dynamic> data) => jsonEncode({
  'success': true,
  'exit_code': 0,
  'data': data,
});

String schedulerError(
  String code, {
  String message = '',
  Map<String, dynamic>? data,
}) => jsonEncode({
  'success': false,
  'exit_code': 1,
  'error': message.isEmpty ? code : message,
  'code': code,
  if (data != null) 'data': data,
});

Map<String, dynamic>? decodeSchedulerInput(String? input) {
  if (input == null) return null;
  return Map<String, dynamic>.from(jsonDecode(input) as Map);
}

/// Fake raw FFI that records every export call and answers from handlers.
class FakeSchedulerFfi implements SchedulerFfi {
  final List<SchedulerCallRecord> calls = [];
  final Map<String, String Function(String? inputJson)> handlers = {};

  void on(String export, String Function(String? inputJson) handler) {
    handlers[export] = handler;
  }

  List<SchedulerCallRecord> callsFor(String export) =>
      calls.where((call) => call.export == export).toList(growable: false);

  @override
  String invoke(String export, String? inputJson) {
    calls.add(SchedulerCallRecord(export, inputJson));
    final handler = handlers[export];
    if (handler == null) {
      throw StateError('Unexpected scheduler export: $export');
    }
    return handler(inputJson);
  }
}
