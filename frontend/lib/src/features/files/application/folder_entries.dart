import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/locations_service.dart';
import '../domain/location_models.dart';
import 'files_clock.dart';
import 'files_providers.dart';

part 'folder_entries.g.dart';

/// A failed listing shows its message at once; a retry would keep the loader
/// up while the engine answers the same error again.
Duration? _noRetry(int retryCount, Object error) => null;

/// How old a list from the engine's memory may be before it is read again
/// behind the one on screen.
const listingFreshFor = Duration(seconds: 30);

/// The folders that are listed right now, wherever they show: a tab, a column,
/// a phone page or the destination picker. [FolderEntries] keeps [ids].
class OpenListings {
  final Set<String> ids = {};

  /// When the app last changed a folder. A list the engine remembers from
  /// before that may be wrong.
  DateTime? changedAt;
}

@Riverpod(keepAlive: true)
OpenListings openListings(Ref ref) => OpenListings();

/// Reads every listed folder that [changed] names again, once.
void refreshOpenListings(Ref ref, bool Function(String folderId) changed) {
  final open = ref.read(openListingsProvider)
    ..changedAt = ref.read(filesClockProvider)();
  for (final id in open.ids.where(changed).toList()) {
    unawaited(ref.read(folderEntriesProvider(id).notifier).refresh());
  }
}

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
    // The notifier outlives a rebuild, and onDispose runs before each one.
    _disposed = false;
    _service = ref.read(locationsServiceProvider);
    _folderId = folderId;
    final open = ref.read(openListingsProvider).ids..add(folderId);
    ref.onDispose(() {
      _disposed = true;
      open.remove(folderId);
      _stopActive();
    });
    final generation = _stopActive();
    // A start failure is thrown from build, so Riverpod sets the error state.
    final listing = await _service.openListing(folderId);
    if (!_isCurrent(generation)) {
      unawaited(_service.cancel(listing.id).catchError((_) {}));
      return const FolderListing();
    }
    _listingId = listing.id;
    unawaited(_load(listing, generation));
    return const FolderListing();
  }

  /// Shows the listing that [build] started. A list from the engine's memory
  /// that is not fresh is read again while it stays on screen.
  Future<void> _load(StartedListing listing, int generation) async {
    await _poll(listing.id, generation);
    final cachedAt = listing.cachedAt;
    if (cachedAt == null || !_isCurrent(generation)) return;
    final age = ref.read(filesClockProvider)().difference(cachedAt);
    final changedAt = ref.read(openListingsProvider).changedAt;
    if (age > listingFreshFor ||
        (changedAt != null && !cachedAt.isAfter(changedAt))) {
      await _reread();
    }
  }

  /// Reads the folder again behind the list on screen, which stays until the
  /// new one is complete. Without a network the old list stays: it has more
  /// than the items kept on this device.
  Future<void> _reread() async {
    final generation = _stopActive();
    try {
      final listing = await _service.openListing(_folderId, refresh: true);
      if (!_isCurrent(generation)) {
        unawaited(_service.cancel(listing.id).catchError((_) {}));
        return;
      }
      _listingId = listing.id;
      final collected = <FileEntry>[];
      while (true) {
        final batch = await _service.next(listing.id);
        if (!_isCurrent(generation)) return;
        collected.addAll(batch.items);
        if (batch.offline) {
          _listingId = null;
          return;
        }
        if (batch.done) break;
      }
      _listingId = null;
      state = AsyncData(
        FolderListing(items: List.unmodifiable(collected), done: true),
      );
    } catch (error, stack) {
      if (!_isCurrent(generation)) return;
      _listingId = null;
      debugPrint('[FolderEntries] reread failed: ${_codeOf(error)}');
      if (_codeOf(error) == 'NOT_FOUND') state = AsyncError(error, stack);
    }
  }

  /// Pull-to-refresh and the refresh command. Entries stay on screen until
  /// the first batch of the new listing replaces them.
  Future<void> refresh() async {
    final generation = _stopActive();
    try {
      final listing = await _service.openListing(_folderId, refresh: true);
      if (!_isCurrent(generation)) {
        unawaited(_service.cancel(listing.id).catchError((_) {}));
        return;
      }
      _listingId = listing.id;
      await _poll(listing.id, generation);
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
    // A big folder comes in hundreds of batches, and the screen sorts every
    // list it gets. After the first batch it gets a few lists a second.
    final sinceShown = Stopwatch();
    try {
      while (true) {
        final batch = await _service.next(listingId);
        if (!_isCurrent(generation)) return;
        collected.addAll(batch.items);
        if (batch.done ||
            !sinceShown.isRunning ||
            sinceShown.elapsed >= const Duration(milliseconds: 250)) {
          sinceShown
            ..reset()
            ..start();
          state = AsyncData(
            FolderListing(
              items: List.unmodifiable(collected),
              done: batch.done,
              offline: batch.offline,
            ),
          );
        }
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
