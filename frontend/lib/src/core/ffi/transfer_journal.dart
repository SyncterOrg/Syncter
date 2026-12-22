import 'package:flutter/foundation.dart';

import 'repository.dart';

/// A restore or download that can be paused and resumed later. The password
/// is never part of it; the resume path reads the key from the vault again.
@immutable
class TransferRequest {
  const TransferRequest({
    required this.id,
    required this.kind,
    this.repositoryId = '',
    this.remote = '',
    this.path = '',
    this.snapshotId = '',
    this.destPath = '',
    this.paths = const [],
    this.directoryHandleToken = '',
    this.outputPath = '',
    this.overwrite = 'if-changed',
    this.dryRun = false,
    this.delete = false,
    this.confirmDelete = false,
    this.sparse = false,
    this.createdAtMillis = 0,
  });

  final String id;
  final String kind;
  final String repositoryId;
  final String remote;
  final String path;
  final String snapshotId;
  final String destPath;
  final List<String> paths;
  final String directoryHandleToken;
  final String outputPath;
  final String overwrite;
  final bool dryRun;
  final bool delete;
  final bool confirmDelete;
  final bool sparse;
  final int createdAtMillis;

  TransferRequest copyWith({
    String? id,
    String? repositoryId,
    String? remote,
    String? path,
    String? snapshotId,
    String? destPath,
    List<String>? paths,
    String? directoryHandleToken,
    String? outputPath,
    String? overwrite,
    bool? dryRun,
    bool? delete,
    bool? confirmDelete,
    bool? sparse,
    int? createdAtMillis,
  }) => TransferRequest(
    id: id ?? this.id,
    kind: kind,
    repositoryId: repositoryId ?? this.repositoryId,
    remote: remote ?? this.remote,
    path: path ?? this.path,
    snapshotId: snapshotId ?? this.snapshotId,
    destPath: destPath ?? this.destPath,
    paths: paths ?? this.paths,
    directoryHandleToken: directoryHandleToken ?? this.directoryHandleToken,
    outputPath: outputPath ?? this.outputPath,
    overwrite: overwrite ?? this.overwrite,
    dryRun: dryRun ?? this.dryRun,
    delete: delete ?? this.delete,
    confirmDelete: confirmDelete ?? this.confirmDelete,
    sparse: sparse ?? this.sparse,
    createdAtMillis: createdAtMillis ?? this.createdAtMillis,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'repository_id': repositoryId,
    'remote': remote,
    'path': path,
    'snapshot_id': snapshotId,
    'dest_path': destPath,
    'paths': paths,
    // directory_handle_token is a live browser handle grant, never a disk
    // value. A restore into a browser folder cannot resume after a restart.
    'output_path': outputPath,
    'overwrite': overwrite,
    'dry_run': dryRun,
    'delete': delete,
    'confirm_delete': confirmDelete,
    'sparse': sparse,
    'created_at': createdAtMillis,
  };

  factory TransferRequest.fromJson(Map<String, dynamic> json) =>
      TransferRequest(
        id: (json['id'] ?? '').toString(),
        kind: (json['kind'] ?? '').toString(),
        repositoryId: (json['repository_id'] ?? '').toString(),
        remote: (json['remote'] ?? '').toString(),
        path: (json['path'] ?? '').toString(),
        snapshotId: (json['snapshot_id'] ?? '').toString(),
        destPath: (json['dest_path'] ?? '').toString(),
        paths: List<String>.from(
          (json['paths'] as List? ?? const []).map((e) => '$e'),
        ),
        outputPath: (json['output_path'] ?? '').toString(),
        overwrite: (json['overwrite'] ?? 'if-changed').toString(),
        dryRun: json['dry_run'] == true,
        delete: json['delete'] == true,
        confirmDelete: json['confirm_delete'] == true,
        sparse: json['sparse'] == true,
        createdAtMillis: (json['created_at'] as num?)?.toInt() ?? 0,
      );

  /// True when Pause can keep this job for Resume. An export writes one
  /// archive from start to end, so it only has Cancel.
  bool get pausable =>
      kind == TransferKinds.restore ||
      kind == TransferKinds.restoreToDirectory ||
      kind == TransferKinds.downloadArchive ||
      kind == TransferKinds.extractSelection;

  /// Whether this request may be written to disk for resume after a restart.
  /// A restore into a browser folder needs its fresh directory handle grant,
  /// which cannot be persisted, so it is never stored.
  bool get persistable =>
      pausable &&
      kind != TransferKinds.restoreToDirectory &&
      directoryHandleToken.isEmpty;
}

abstract final class TransferKinds {
  static const restore = 'restore';
  static const restoreToDirectory = 'restoreToDirectory';
  static const exportArchive = 'exportArchive';
  static const downloadArchive = 'downloadArchive';
  static const extractSelection = 'extractSelection';

  static const restoreKinds = {
    restore,
    restoreToDirectory,
    exportArchive,
    downloadArchive,
  };
}

/// A restore or download was started while another one still runs.
const transferBusy = FfiException(
  'repository locked by a running transfer',
  code: 'TRANSFER_BUSY',
);

/// In-memory journal of restores and downloads that started on this process.
/// The presentation layer calls the FFI repository directly for some
/// downloads; the journal lets the application controllers pause them and
/// remember what to restart without touching presentation files.
class TransferJournal {
  TransferJournal._();

  static int _seq = 0;
  static final Map<String, TransferRequest> _active = {};

  static TransferRequest begin({
    required String kind,
    required String remote,
    required String path,
    String repositoryId = '',
    String snapshotId = '',
    String destPath = '',
    List<String> paths = const [],
    String directoryHandleToken = '',
    String outputPath = '',
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  }) {
    final request = TransferRequest(
      id: 'transfer-${DateTime.now().microsecondsSinceEpoch}-${++_seq}',
      kind: kind,
      repositoryId: repositoryId,
      remote: remote,
      path: path,
      snapshotId: snapshotId,
      destPath: destPath,
      paths: List.unmodifiable(paths),
      directoryHandleToken: directoryHandleToken,
      outputPath: outputPath,
      overwrite: overwrite,
      dryRun: dryRun,
      delete: delete,
      confirmDelete: confirmDelete,
      sparse: sparse,
      createdAtMillis: DateTime.now().millisecondsSinceEpoch,
    );
    _active[request.id] = request;
    return request;
  }

  static TransferRequest? latestOfKind(String kind) {
    TransferRequest? found;
    for (final entry in _active.values) {
      if (entry.kind == kind) {
        if (found == null || entry.createdAtMillis >= found.createdAtMillis) {
          found = entry;
        }
      }
    }
    return found;
  }

  static void remove(String id) {
    _active.remove(id);
  }

  static void clear() {
    _active.clear();
  }

  static List<TransferRequest> get active => List.unmodifiable(_active.values);
}
