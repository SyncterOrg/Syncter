import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// The one private file every secure value on Linux lives in.
///
/// Syncter never uses the system keyring there: every read, write and delete
/// answers from `syncter-background-key.json` in the data folder, owner-only
/// 0600 from the first byte, written atomically with the temp file removed
/// when a write fails, and never logged. Every store shares the file, so a
/// read-merge-write keeps the values another store already put there; an
/// in-process queue plus an owner-only sidecar lock file takes turns at it
/// inside this isolate and against a second app instance.
///
/// A file that exists but cannot be read or parsed throws instead of
/// reading as empty: "nothing readable" is never "no values", so a damaged
/// record is reported and no write replaces it.
class FileSecureStorage extends FlutterSecureStorage {
  FileSecureStorage({
    Future<File> Function()? file,
    Future<void> Function(String path)? restrictToOwner,
  }) : _file = file,
       _restrictToOwnerOverride = restrictToOwner;

  static const fileName = 'syncter-background-key.json';

  /// One queue per file path, so every store in this isolate takes its turn
  /// at the shared file.
  static final _inProcessLocks = <String, Future<void>>{};

  final Future<File> Function()? _file;
  final Future<void> Function(String path)? _restrictToOwnerOverride;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => (await _readFile())[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      await delete(key: key);
      return;
    }
    await _withFileLock(() async {
      final values = await _readFile();
      values[key] = value;
      await _writeFile(values);
    });
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _withFileLock(() async {
      final values = await _readFile();
      if (!values.containsKey(key)) return;
      values.remove(key);
      if (values.isEmpty) {
        await _deleteFile();
      } else {
        await _writeFile(values);
      }
    });
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => await read(key: key) != null;

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => await _readFile();

  /// The file is shared by every store, so "all" has no owner: clearing it
  /// here would delete the background record and the sharing identity of a
  /// second store. Nothing in the app calls this; it throws rather than
  /// reach the system keyring.
  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw UnsupportedError(
      'The private file holds every store\'s values; there is no deleteAll '
      'on Linux.',
    );
  }

  /// Takes a turn at the shared file: every store in this isolate queues
  /// behind the one already writing, and a sidecar lock file does the same
  /// for a second app instance. Without it a read-merge-write by one store
  /// can start before the other's rename and drop its value.
  ///
  /// The lock is not reentrant: a body that writes to this same file would
  /// queue behind itself.
  Future<T> _withFileLock<T>(Future<T> Function() body) async {
    final path = (await _resolveFile()).path;
    final previous = _inProcessLocks[path] ?? Future<void>.value();
    final turn = Completer<void>();
    _inProcessLocks[path] = turn.future;
    try {
      await previous;
      return await _exclusively(path, body);
    } finally {
      if (identical(_inProcessLocks[path], turn.future)) {
        unawaited(_inProcessLocks.remove(path));
      }
      turn.complete();
    }
  }

  /// Serialises against other processes through an owner-only sidecar lock
  /// file. Dart's lock is not a waiting one: while another process holds the
  /// lock it fails with "resource temporarily unavailable", so the turn is
  /// retried briefly — the holder's critical section is one small file write.
  /// A filesystem where no lock can be taken at all must not block saving:
  /// after the budget the body runs with only the in-process queue, which is
  /// exactly the protection this had before, never less.
  Future<T> _exclusively<T>(String path, Future<T> Function() body) async {
    final lock = File('$path.lock');
    RandomAccessFile? handle;
    try {
      await lock.parent.create(recursive: true);
      handle = await lock.open(mode: FileMode.append);
    } on Object {
      return body();
    }
    var locked = false;
    Object? lastError;
    for (var attempt = 0; attempt < 25 && !locked; attempt++) {
      try {
        await handle.lock(FileLock.exclusive);
        locked = true;
      } on FileSystemException catch (error) {
        lastError = error;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      } on Object catch (error) {
        lastError = error;
        break;
      }
    }
    if (!locked) {
      debugPrint(
        '[FileSecureStorage] file lock unavailable: '
        '${lastError.runtimeType}',
      );
      try {
        await handle.close();
      } on Object {
        // The body decides what the caller sees.
      }
      return body();
    }
    try {
      return await body();
    } finally {
      try {
        await handle.unlock();
      } on Object {
        // Closing below releases the lock either way.
      }
      await handle.close();
    }
  }

  Future<File> _resolveFile() async {
    final custom = _file;
    if (custom != null) return custom();
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/$fileName');
  }

  /// Reads the private file. A missing file reads as no values; a file that
  /// exists but cannot be read or parsed throws, so a damaged record is
  /// reported instead of silently treated as empty.
  Future<Map<String, String>> _readFile() async {
    final file = await _resolveFile();
    final bool exists;
    try {
      exists = await file.exists();
    } on Object {
      throw FileSystemException(
        'The secure file could not be read.',
        file.path,
      );
    }
    if (!exists) return <String, String>{};
    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } on Object {
      throw FileSystemException(
        'The secure file could not be read.',
        file.path,
      );
    }
    if (decoded is! Map) {
      throw FileSystemException(
        'The secure file could not be read.',
        file.path,
      );
    }
    final values = <String, String>{};
    decoded.forEach((key, value) {
      if (value != null) values[key.toString()] = value.toString();
    });
    return values;
  }

  /// Writes the private file atomically, owner-only: the temp
  /// file is restricted to the owner while it is still empty, then renamed
  /// over the previous generation, so no reader ever sees a shared file with
  /// content in it. A failed write removes the temp file again, so a
  /// half-written copy never outlives the attempt.
  Future<void> _writeFile(Map<String, String> values) async {
    final file = await _resolveFile();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    final encoded = jsonEncode(values);
    try {
      final handle = await temp.open(mode: FileMode.write);
      try {
        await _restrictToOwner(temp.path);
        await handle.writeString(encoded);
        await handle.flush();
      } finally {
        await handle.close();
      }
    } on Object {
      await _deleteQuietly(temp);
      rethrow;
    }
    try {
      await temp.rename(file.path);
    } on FileSystemException {
      // Windows cannot rename over an existing file; the storage is Linux
      // only, but keep the recovery the write path needs. The temp file is
      // kept if the second rename fails too: it then holds the newest
      // complete record and the main file may already be gone.
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
    }
  }

  Future<void> _deleteQuietly(File target) async {
    try {
      if (await target.exists()) await target.delete();
    } on Object {
      // A leftover temp file is truncated by the next write; never mask the
      // original failure with a cleanup error.
    }
  }

  Future<void> _deleteFile() async {
    try {
      final file = await _resolveFile();
      for (final target in [file, File('${file.path}.tmp')]) {
        if (await target.exists()) await target.delete();
      }
    } on Object {
      // A leftover file only delays the next write; never fail on it.
    }
  }

  /// Owner-only (0600): the record is a secret, so nobody else may read the
  /// file. A refused chmod fails the write instead of leaving
  /// the key where others could reach it. [FileSecureStorage]'s
  /// `restrictToOwner` parameter replaces this call in tests.
  Future<void> _restrictToOwner(String path) async {
    final override = _restrictToOwnerOverride;
    if (override != null) {
      await override(path);
      return;
    }
    final result = await Process.run('chmod', ['600', path]);
    if (result.exitCode != 0) {
      throw FileSystemException(
        'The background key file could not be made private.',
        path,
      );
    }
  }
}
