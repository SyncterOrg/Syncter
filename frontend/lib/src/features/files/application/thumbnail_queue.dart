import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/locations_service.dart';
import '../domain/backup_versions.dart';
import '../domain/file_actions.dart';
import '../domain/location_models.dart';
import 'backup_places.dart';
import 'files_providers.dart';

part 'thumbnail_queue.g.dart';

/// Fetches image thumbnails for visible tiles: at most [limit] at a time,
/// each under [thumbnailLimitBytes]. A tile that scrolls away cancels its
/// request; a cancelled copy stops in the engine.
class ThumbnailQueue {
  ThumbnailQueue(this._service, {this.limit = 3, this.backupCopy});

  final LocationsService _service;

  /// Reads a file of a backup version, which the engine opens another way.
  final Future<String> Function(FileEntry entry)? backupCopy;
  final int limit;

  final List<_Request> _waiting = [];
  final Map<String, _Request> _byToken = {};
  int _running = 0;

  /// A local path for [entry]'s thumbnail, or null when it has none: not an
  /// image, too large, or cancelled. [token] names the request for [cancel].
  Future<String?> request(FileEntry entry, {required String token}) {
    if (!hasThumbnail(entry.name) || entry.size > thumbnailLimitBytes) {
      return Future.value(null);
    }
    final request = _Request(entry, token);
    _byToken[token] = request;
    _waiting.add(request);
    _pump();
    return request.done.future;
  }

  /// Gives up a request: removes it while it waits, or stops its copy while
  /// it runs. An unknown token does nothing.
  void cancel(String token) {
    final request = _byToken.remove(token);
    if (request == null) return;
    _waiting.remove(request);
    if (!request.done.isCompleted) request.done.complete(null);
    if (request.started) {
      unawaited(
        _service
            .cancelLocalCopy(token)
            .catchError((Object _) => Future<void>.value()),
      );
    }
  }

  void _pump() {
    while (_running < limit && _waiting.isNotEmpty) {
      final request = _waiting.removeAt(0);
      request.started = true;
      _running++;
      unawaited(_run(request));
    }
  }

  Future<void> _run(_Request request) async {
    try {
      final backupCopy = this.backupCopy;
      final path = backupCopy != null && isSnapshotLocationId(request.entry.id)
          ? await backupCopy(request.entry)
          : (await _service.localCopy(
              id: request.entry.id,
              requestId: request.token,
              maxBytes: thumbnailLimitBytes,
            )).path;
      if (!request.done.isCompleted) request.done.complete(path);
    } on Object catch (error) {
      // A tile that left the grid cancels its copy; that is not a failure.
      final cancelled =
          error is LocationsException && error.code == 'CANCELLED';
      if (!cancelled) {
        debugPrint('[ThumbnailQueue] request failed: ${error.runtimeType}');
      }
      if (!request.done.isCompleted) request.done.complete(null);
    } finally {
      _running--;
      _byToken.remove(request.token);
      _pump();
    }
  }
}

class _Request {
  _Request(this.entry, this.token);

  final FileEntry entry;
  final String token;
  final Completer<String?> done = Completer<String?>();
  bool started = false;
}

var _tokenSeq = 0;

/// A request token for one thumbnail, unique for the run.
String newThumbnailToken() {
  _tokenSeq++;
  return 'thumb-${DateTime.now().microsecondsSinceEpoch}-$_tokenSeq';
}

/// The thumbnail queue shared by every folder view. Kept alive so the limit
/// holds across folders.
@Riverpod(keepAlive: true)
ThumbnailQueue thumbnailQueue(Ref ref) => ThumbnailQueue(
  ref.watch(locationsServiceProvider),
  backupCopy: ref.watch(backupItemCopyProvider),
);
