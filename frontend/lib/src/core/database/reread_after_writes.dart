import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

/// Reads the provider of [ref] again after a write to [tables], at most once a
/// second: a running job writes its progress all the time.
void rereadAfterWrites(
  Ref ref,
  AppDatabase database,
  List<TableInfo<Table, dynamic>> tables,
) {
  Timer? timer;
  final writes = database
      .tableUpdates(TableUpdateQuery.onAllTables(tables))
      .listen((_) {
        timer ??= Timer(const Duration(seconds: 1), ref.invalidateSelf);
      });
  ref.onDispose(() {
    timer?.cancel();
    unawaited(writes.cancel());
  });
}
