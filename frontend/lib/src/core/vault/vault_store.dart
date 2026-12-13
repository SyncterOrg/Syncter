import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'vault_models.dart';

abstract interface class VaultStore {
  Future<VaultRecord?> read();
  Future<void> write(VaultRecord record);
  Future<void> delete();

  /// Runs [body] while holding the cross-process vault lock, so a
  /// read-modify-write is not interleaved with the syncter CLI's.
  Future<T> locked<T>(Future<T> Function() body);
}

class MemoryVaultStore implements VaultStore {
  VaultRecord? _record;

  @override
  Future<VaultRecord?> read() async => _record;

  @override
  Future<void> write(VaultRecord record) async => _record = record;

  @override
  Future<void> delete() async => _record = null;

  @override
  Future<T> locked<T>(Future<T> Function() body) => body();
}

class FileVaultStore implements VaultStore {
  FileVaultStore(this.file);

  final File file;

  /// Serializes lockers inside this isolate; fcntl locks do not exclude
  /// holders in the same process.
  Future<void> _tail = Future<void>.value();

  File get _backup => File('${file.path}.bak');
  File get _temp => File('${file.path}.tmp');

  static Future<FileVaultStore> openDefault() async {
    final directory = await getApplicationSupportDirectory();
    return FileVaultStore(File('${directory.path}/syncter-vault.json'));
  }

  @override
  Future<VaultRecord?> read() async {
    if (await file.exists()) {
      try {
        return VaultRecord.decode(await file.readAsString());
      } on Object {
        // Fall through to the previous generation.
      }
    }
    if (await _backup.exists()) {
      try {
        return VaultRecord.decode(await _backup.readAsString());
      } on Object {
        // Corrupt main and backup: report as unavailable.
      }
    }
    return null;
  }

  @override
  Future<void> write(VaultRecord record) async {
    await file.parent.create(recursive: true);
    await _temp.writeAsString(record.encode(), flush: true);
    if (await file.exists()) {
      try {
        await file.copy(_backup.path);
      } on Object {
        // A backup is best effort; the temp file is still intact.
      }
    }
    try {
      await _temp.rename(file.path);
    } on FileSystemException {
      // Windows cannot rename over an existing file.
      if (await file.exists()) await file.delete();
      await _temp.rename(file.path);
    }
  }

  @override
  Future<void> delete() async {
    for (final target in [file, _backup, _temp]) {
      if (await target.exists()) await target.delete();
    }
  }

  @override
  Future<T> locked<T>(Future<T> Function() body) {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return _runLocked(previous, done, body);
  }

  Future<T> _runLocked<T>(
    Future<void> previous,
    Completer<void> done,
    Future<T> Function() body,
  ) async {
    await previous;
    RandomAccessFile? raf;
    try {
      final lockFile = File('${file.path}.lock');
      await lockFile.parent.create(recursive: true);
      raf = await lockFile.open(mode: FileMode.append);
      await raf.lock(FileLock.blockingExclusive);
      try {
        return await body();
      } finally {
        try {
          await raf.unlock();
        } on Object {
          // Closing the handle releases the lock anyway.
        }
      }
    } finally {
      if (raf != null) {
        try {
          await raf.close();
        } on Object {
          // A close failure must not hide [body]'s result.
        }
      }
      done.complete();
    }
  }
}
