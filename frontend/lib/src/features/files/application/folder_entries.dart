import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/locations_service.dart';
import '../domain/location_models.dart';
import 'files_providers.dart';

part 'folder_entries.g.dart';

/// A failed listing shows its message at once; a retry would keep the loader
/// up while the engine answers the same error again.
Duration? _noRetry(int retryCount, Object error) => null;

/// Live entries of one folder. Starts a listing, appends each batch as it
/// arrives, and cancels the listing when the folder is left.
@Riverpod(retry: _noRetry)
class FolderEntries extends _$FolderEntries {
  late LocationsService _service;
  late String _folderId;
  String? _listingId;
  int _generation = 0;
  bool _disposed = false;

  @override
  Future<FolderListing> build(String folderId) async {
    _service = ref.read(locationsServiceProvider);
    _folderId = folderId;
    ref.onDispose(() {
      _disposed = true;
      _stopActive();
    });
    final generation = _stopActive();
    // A start failure is thrown from build, so Riverpod sets the error state.
    final listingId = await _service.startListing(folderId, refresh: false);
    if (!_isCurrent(generation)) {
      unawaited(_service.cancel(listingId).catchError((_) {}));
      return const FolderListing();
    }
    _listingId = listingId;
    unawaited(_poll(listingId, generation));
    return const FolderListing();
  }

  /// Pull-to-refresh and the refresh command. Entries stay on screen until
  /// the first batch of the new listing replaces them.
  Future<void> refresh() async {
    final generation = _stopActive();
    try {
      final listingId = await _service.startListing(_folderId, refresh: true);
      if (!_isCurrent(generation)) {
        unawaited(_service.cancel(listingId).catchError((_) {}));
        return;
      }
      _listingId = listingId;
      await _poll(listingId, generation);
    } catch (error, stack) {
      if (!_isCurrent(generation)) return;
      debugPrint('[FolderEntries] refresh failed: ${_codeOf(error)}');
      state = AsyncError(error, stack);
    }
  }

  Future<void> _poll(String listingId, int generation) async {
    // Let Riverpod finish the build before the first batch lands.
    await Future<void>.delayed(Duration.zero);
    final collected = <FileEntry>[];
    try {
      while (true) {
        final batch = await _service.next(listingId);
        if (!_isCurrent(generation)) return;
        collected.addAll(batch.items);
        state = AsyncData(
          FolderListing(items: List.unmodifiable(collected), done: batch.done),
        );
        if (batch.done) {
          _listingId = null;
          return;
        }
      }
    } catch (error, stack) {
      if (!_isCurrent(generation)) return;
      _listingId = null;
      debugPrint('[FolderEntries] listing failed: ${_codeOf(error)}');
      state = AsyncError(error, stack);
    }
  }

  /// Ends the running listing. Bumping the generation makes any pending poll
  /// return without touching state.
  int _stopActive() {
    _generation++;
    final listingId = _listingId;
    _listingId = null;
    if (listingId != null) {
      unawaited(_service.cancel(listingId).catchError((_) {}));
    }
    return _generation;
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;
}

String _codeOf(Object error) =>
    error is LocationsException ? error.code : error.runtimeType.toString();
