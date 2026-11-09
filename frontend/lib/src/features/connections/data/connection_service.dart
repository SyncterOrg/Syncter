import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart' as db;
import '../domain/connection.dart';

part 'connection_service.g.dart';

@riverpod
ConnectionService connectionService(Ref ref) {
  return ConnectionService(ref.watch(db.appDatabaseProvider));
}

class ConnectionService {
  final db.AppDatabase _database;

  ConnectionService(this._database);

  Future<List<Connection>> getAllConnections() async {
    final rows = await _database.select(_database.connections).get();
    return rows.map(_mapConnectionRow).toList();
  }

  Future<Connection?> getConnection(String id) async {
    final query = _database.select(_database.connections)
      ..where((t) => t.id.equals(id));
    final rows = await query.get();
    if (rows.isEmpty) return null;
    return _mapConnectionRow(rows.first);
  }

  Future<List<Connection>> getConnectionsByProvider(String provider) async {
    final query = _database.select(_database.connections)
      ..where((t) => t.provider.equals(provider));
    final rows = await query.get();
    return rows.map(_mapConnectionRow).toList();
  }

  Future<Connection> addOrUpdateConnection(Connection connection) async {
    final now = DateTime.now();
    final effective = connection.id.isEmpty
        ? connection.copyWith(
            id: const Uuid().v4(),
            createdAt: now,
            updatedAt: now,
          )
        : connection.copyWith(updatedAt: now);

    await _database
        .into(_database.connections)
        .insertOnConflictUpdate(_mapConnectionToCompanion(effective));

    return effective;
  }

  Future<void> deleteConnection(String id) async {
    await (_database.delete(
      _database.connections,
    )..where((t) => t.id.equals(id))).go();
  }

  Future<bool> hasConnections() async {
    final count = await _database.connections.count().getSingle();
    return count > 0;
  }

  Future<void> deleteAllConnections() async {
    await _database.delete(_database.connections).go();
  }

  Connection _mapConnectionRow(db.Connection row) {
    return Connection(
      id: row.id,
      provider: row.provider,
      displayName: row.displayName,
      rcloneConfig: row.rcloneConfig,
      refreshToken: row.refreshToken,
      tokenExpiresAt: row.tokenExpiresAt != null
          ? DateTime.fromMillisecondsSinceEpoch(row.tokenExpiresAt!)
          : null,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row.createdAt),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row.updatedAt),
    );
  }

  db.ConnectionsCompanion _mapConnectionToCompanion(Connection connection) {
    return db.ConnectionsCompanion.insert(
      id: connection.id,
      provider: connection.provider,
      displayName: connection.displayName,
      rcloneConfig: connection.rcloneConfig,
      refreshToken: drift.Value(connection.refreshToken),
      tokenExpiresAt: drift.Value(
        connection.tokenExpiresAt?.millisecondsSinceEpoch,
      ),
      createdAt: connection.createdAt.millisecondsSinceEpoch,
      updatedAt: connection.updatedAt.millisecondsSinceEpoch,
    );
  }
}
