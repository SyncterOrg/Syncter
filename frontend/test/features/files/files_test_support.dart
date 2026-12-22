import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Success envelope in the engine's shape.
Map<String, dynamic> okEnvelope([Object? data]) => {
  'success': true,
  'exit_code': 0,
  if (data != null) 'data': data,
};

/// Failure envelope in the engine's shape.
Map<String, dynamic> failEnvelope(String code) => {
  'success': false,
  'exit_code': 1,
  'error': 'failed',
  'code': code,
};

/// A folder entry as the engine sends it.
Map<String, dynamic> entryJson(
  String name, {
  bool folder = false,
  int size = 0,
  String? modified,
  String parent = 'local:home',
}) => {
  'id': '$parent/$name',
  'name': name,
  'path': name,
  'is_folder': folder,
  'size': size,
  if (modified != null) 'modified': modified,
};

/// Polls [condition] until it holds, yielding to the event loop each time.
Future<void> waitUntil(bool Function() condition, {int attempts = 500}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  fail('condition not met after $attempts attempts');
}

/// A handler answers one engine export with an envelope.
typedef FakeHandler = FutureOr<Map<String, dynamic>> Function(String payload);

/// One call the app made to the engine.
class FakeCall {
  const FakeCall(this.method, this.payload);

  final String method;
  final String payload;
}

/// Stands in for the native engine: records every call and answers each
/// export from its handler. Exports without a handler succeed with no data.
class FakeEngine {
  FakeEngine([Map<String, FakeHandler> handlers = const {}])
    : _handlers = {...handlers};

  final Map<String, FakeHandler> _handlers;
  final List<FakeCall> calls = [];

  Future<Map<String, dynamic>> invoke(String method, String payload) async {
    calls.add(FakeCall(method, payload));
    final handler = _handlers[method];
    return handler == null ? okEnvelope() : handler(payload);
  }

  List<FakeCall> callsTo(String method) => [
    for (final call in calls)
      if (call.method == method) call,
  ];
}

/// A Location as `LocationsList` and `LocationsResolve` send it.
Map<String, dynamic> locationJson(
  String id, {
  String kind = 'local',
  String backend = 'local',
  Map<String, bool> capabilities = const {},
}) => {
  'id': id,
  'kind': kind,
  'backend': backend,
  'capabilities': capabilities,
};

/// Capabilities of a local folder (system Trash, no storage trash).
const localCaps = {
  'read': true,
  'write': true,
  'rename': true,
  'move': true,
  'delete': true,
  'system_trash': true,
};

/// Capabilities of a plain S3 connection: nothing is kept after a delete.
const plainS3Caps = {
  'read': true,
  'write': true,
  'rename': true,
  'move': true,
  'delete': true,
  'delete_forever': true,
  'server_copy': true,
  'needs_network': true,
};

/// Capabilities of a Drive connection: the storage keeps its own trash.
const driveCaps = {
  'read': true,
  'write': true,
  'rename': true,
  'move': true,
  'delete': true,
  'own_trash': true,
  'versioning': true,
  'server_copy': true,
  'needs_network': true,
};

/// Capabilities of a storage the app cannot change (read only).
const readOnlyCaps = {'read': true, 'needs_network': true};

/// A transfer job as `TransfersList` sends it.
Map<String, dynamic> jobJson(
  String id, {
  String kind = 'copy',
  String state = 'running',
  String source = 'local:home/brief.pdf',
  String dest = 'conn:abc',
  int bytesDone = 0,
  int bytesTotal = 0,
  int itemsDone = 0,
  int itemsTotal = 0,
  String current = '',
  Map<String, dynamic>? clash,
  String errorCode = '',
  String errorMessage = '',
}) => {
  'id': id,
  'kind': kind,
  'source': source,
  'dest': dest,
  'state': state,
  'bytes_done': bytesDone,
  'bytes_total': bytesTotal,
  'items_done': itemsDone,
  'items_total': itemsTotal,
  'current': current,
  if (clash != null) 'clash': clash,
  if (errorCode.isNotEmpty) 'error_code': errorCode,
  if (errorMessage.isNotEmpty) 'error_message': errorMessage,
  'created_at': '2026-12-20T08:00:00.000000000Z',
  'updated_at': '2026-12-20T08:00:00.000000000Z',
};

/// A clash as the engine sends it on a job in `needs_answer`.
Map<String, dynamic> clashJson({String name = 'brief.pdf', int more = 6}) => {
  'name': name,
  'target': 'conn:abc/$name',
  'source_size': 2100000,
  'target_size': 2000000,
  'more': more,
  'replace_loses_old': true,
};
