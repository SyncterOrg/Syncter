import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:flutter/foundation.dart';

QueryExecutor openAppDatabaseConnection() {
  return DatabaseConnection.delayed(_openWebDatabase());
}

Future<DatabaseConnection> _openWebDatabase() async {
    final result = await WasmDatabase.open(
      databaseName: 'restic_client',
      sqlite3Uri: Uri.parse('sqlite3.wasm'),
      driftWorkerUri: Uri.parse('drift_worker.dart.js'),
      moveExistingIndexedDbToOpfs: true,
    );

    final missingFeatures = result.missingFeatures.isEmpty
        ? '<none>'
        : result.missingFeatures.map((feature) => feature.name).join(',');
    debugPrint(
      '[AppDatabase] Web storage=${result.chosenImplementation.name} '
      'missing=$missingFeatures',
    );
    return result.resolvedExecutor;
}