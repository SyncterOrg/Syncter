import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform/bounded_image.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/platform/folder_archive.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/extract_progress.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../sharing/presentation/share_file_screen.dart';
import 'thumbnail_loader.dart';

enum FilesLayout { mosaic, list, gallery, columns }

enum SnapshotBrowserSortOption {
  nameAsc,
  nameDesc,
  newest,
  oldest,
  sizeAsc,
  sizeDesc,
}

enum FileTypeFilter { all, photos, documents, audio, video, other }

void _snapshotBrowserLog(String message) {
  if (!kDebugMode) return;
  debugPrint('[SnapshotBrowser] $message');
}

Color _previewTint(BuildContext context, Color dark) =>
    Theme.of(context).brightness == Brightness.dark
    ? dark
    : Color.alphaBlend(dark.withValues(alpha: 0.08), context.quietCanvas);

/// Formats [time] as a medium date and short time, e.g. "Thu, Nov 20, 9:14 AM".
///
/// Snapshot times arrive in UTC; they are always shown in local time.
String formatVersionTime(BuildContext context, DateTime time) {
  final localizations = MaterialLocalizations.of(context);
  final local = time.toLocal();
  return '${localizations.formatMediumDate(local)}, '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

/// Browses the contents of a single restic snapshot stored in an rclone
/// backend.  The tree is navigated lazily — each directory is fetched on
/// demand via [FFIRepository.listDir].
class SnapshotBrowserScreen extends ConsumerStatefulWidget {
  final String snapshotID;
  final String password;
  // human-readable version label (date) for the header
  final String snapshotLabel;
  final RepositoryConfig repository;

  /// Root Files destination: title/subtitle are consumer-facing, the back
  /// affordance is omitted, grid view is the default and a search field is
  /// shown above the current folder.
  final bool consumerMode;
  final String? headerSubtitle;
  final VoidCallback? onChangeVersion;

  /// Label of the header link that opens the version (and backup) chooser.
  final String changeVersionLabel;

  const SnapshotBrowserScreen({
    super.key,
    required this.snapshotID,
    required this.password,
    required this.snapshotLabel,
    required this.repository,
    this.consumerMode = false,
    this.headerSubtitle,
    this.onChangeVersion,
    this.changeVersionLabel = 'Change version',
  });

  @override
  ConsumerState<SnapshotBrowserScreen> createState() =>
      _SnapshotBrowserScreenState();
}

class _SnapshotBrowserScreenState extends ConsumerState<SnapshotBrowserScreen> {
  // The shared repository until connected, then a handle bound to this
  // screen's repository (other screens' connects cannot redirect it).
  late FFIRepository _ffiRepository;
  late final SelectedRepositorySessionFacade _repositorySessionFacade;
  late final RepositoryMetadataStore _dataStore;
  late RepositoryConfig _repository;
  bool _disposed = false;
  Future<void>? _connectFuture;
  String? _connectKey;
  bool _reconnectingAuth = false;
  bool _reconnectDialogVisible = false;

  final List<String> _pathStack = ['/'];

  /// Where browsing starts: the deepest folder that the whole version sits
  /// under (e.g. the backed-up folder), not the filesystem root with a dozen
  /// sandbox folders above the user's files.
  String _rootPath = '/';
  final LinkedHashMap<String, List<Map<String, dynamic>>> _loadedEntriesByPath =
      LinkedHashMap();
  final Map<String, Future<List<Map<String, dynamic>>>> _inFlightLoads = {};
  final Map<String, Object> _loadErrors = {};
  final Set<String> _loadingPaths = {};
  final Map<String, Future<List<Map<String, dynamic>>>> _metadataRefreshLoads =
      {};
  final Set<String> _metadataRefreshPaths = {};
  final Set<String> _extracting = {};

  bool _selectMode = false;
  final Set<String> _selectedPaths = {};
  bool _extractingSelection = false;

  FilesLayout _layout = FilesLayout.list;
  SnapshotBrowserSortOption _sortOption = SnapshotBrowserSortOption.nameAsc;
  FileTypeFilter _typeFilter = FileTypeFilter.all;
  // A thumbnail downloads and decodes the whole original image, so only
  // images up to _maxThumbnailBytes get one, a few downloads at a time.
  static const _maxThumbnailBytes = 8 * 1024 * 1024;
  static const _maxThumbnailLoads = 3;
  static const _maxThumbnailsKept = 120;
  final Map<String, Future<Uint8List?>> _thumbFutures = {};
  int _thumbnailLoads = 0;
  final Queue<Completer<void>> _thumbnailWaiters = Queue();
  Map<String, dynamic>? _selectedEntry;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  String get _currentPath => _pathStack.last;

  String get _selectedFileCountLabel =>
      '${_selectedPaths.length} file${_selectedPaths.length == 1 ? '' : 's'}';

  @override
  void initState() {
    super.initState();
    if (widget.consumerMode) {
      _layout = FilesLayout.mosaic;
    }
    _ffiRepository = ref.read(ffiRepositoryProvider);
    _repositorySessionFacade = ref.read(
      selectedRepositorySessionFacadeProvider,
    );
    _dataStore = ref.read(repositoryMetadataStoreProvider);
    _repository = widget.repository;
    unawaited(_openContentRoot());
    _warmupRepo();
  }

  @override
  void dispose() {
    _disposed = true;
    while (_thumbnailWaiters.isNotEmpty) {
      _thumbnailWaiters.removeFirst().complete();
    }
    _searchController.dispose();
    _loadingPaths.clear();
    _metadataRefreshLoads.clear();
    _metadataRefreshPaths.clear();
    super.dispose();
  }

  /// Fire-and-forget: connects + opens the repo so that the first file
  /// extract doesn't need to cold-start SearchKey + LoadIndex (~9 s).
  void _warmupRepo() {
    _ensureConnected()
        .then((_) {
          if (_disposed) return;
          _ffiRepository
              .prepareRepository(widget.password)
              .then((_) {
                _snapshotBrowserLog('warmup: repo prepared');
              })
              .catchError((Object e) {
                _snapshotBrowserLog('warmup: prepareRepository failed: $e');
              });
        })
        .catchError((Object e) {
          _snapshotBrowserLog('warmup: connect failed: $e');
        });
  }

  @override
  void didUpdateWidget(covariant SnapshotBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _repository = widget.repository;
    }
    if (oldWidget.snapshotID != widget.snapshotID) {
      _thumbFutures.clear();
      _invalidateSnapshotCache(oldWidget.snapshotID);
      unawaited(_followNewVersion());
    }
  }

  /// A new version (usually "Latest" moving on after a backup, which can
  /// land while the user is browsing) keeps the folder the user is in when
  /// that folder exists in it too; otherwise it opens its content root.
  Future<void> _followNewVersion() async {
    final snapshotId = widget.snapshotID;
    final path = _currentPath;
    if (path != '/') {
      try {
        await _loadDirectory(path);
        return;
      } on Object {
        // Not in this version: fall back to its content root.
      }
    }
    // The user may have moved on while the folder loaded.
    if (!mounted || snapshotId != widget.snapshotID || _currentPath != path) {
      return;
    }
    setState(() {
      _rootPath = '/';
      _pathStack
        ..clear()
        ..add('/');
    });
    await _openContentRoot();
  }

  /// Steps through folders that hold nothing but one folder, so the first
  /// screen shows the user's files. Stops at the first folder with more than
  /// one entry, a file, or an error, and never overrides navigation the user
  /// has already started.
  Future<void> _openContentRoot() async {
    final snapshotId = widget.snapshotID;
    var path = '/';
    try {
      for (var depth = 0; depth < 48; depth++) {
        final entries = await _loadDirectory(path);
        if (_disposed || snapshotId != widget.snapshotID) return;
        if (entries.length != 1 || entries.first['type'] != 'dir') break;
        final name = entries.first['name'] as String? ?? '';
        if (name.isEmpty) break;
        path = path == '/' ? '/$name' : '$path/$name';
      }
    } catch (error) {
      _snapshotBrowserLog('content root stopped at $path: $error');
    }
    if (!mounted || path == '/') return;
    if (_pathStack.length != 1 || _pathStack.first != '/') return;
    setState(() {
      _rootPath = path;
      _pathStack
        ..clear()
        ..add(path);
    });
    _loadDirectory(path).catchError((_) => const <Map<String, dynamic>>[]);
  }

  String _cacheKey(String path, {String? snapshotID}) {
    return '${snapshotID ?? widget.snapshotID}|${_normalizePath(path)}';
  }

  String _normalizePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return '/';
    }

    final segments = trimmed
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) {
      return '/';
    }
    return '/${segments.join('/')}';
  }

  void _invalidateSnapshotCache(String snapshotID) {
    final prefix = '$snapshotID|';
    _loadedEntriesByPath.removeWhere((key, _) => key.startsWith(prefix));
    _inFlightLoads.removeWhere((key, _) => key.startsWith(prefix));
    _loadErrors.removeWhere((key, _) => key.startsWith(prefix));
    _metadataRefreshLoads.removeWhere((key, _) => key.startsWith(prefix));
    _loadingPaths.removeWhere((key) => key.startsWith(prefix));
    _metadataRefreshPaths.removeWhere((key) => key.startsWith(prefix));
  }

  void _invalidateCurrentPathCache() {
    final normalized = _normalizePath(_currentPath);
    final prefix = '$normalized/';
    final snapshotPrefix = '${widget.snapshotID}|';

    bool matchesCurrentSubtree(String key) {
      if (!key.startsWith(snapshotPrefix)) {
        return false;
      }
      final path = key.substring(snapshotPrefix.length);
      return path == normalized || path.startsWith(prefix);
    }

    _loadedEntriesByPath.removeWhere((key, _) => matchesCurrentSubtree(key));
    _inFlightLoads.removeWhere((key, _) => matchesCurrentSubtree(key));
    _loadErrors.removeWhere((key, _) => matchesCurrentSubtree(key));
    _metadataRefreshLoads.removeWhere((key, _) => matchesCurrentSubtree(key));
    _loadingPaths.removeWhere((key) => matchesCurrentSubtree(key));
    _metadataRefreshPaths.removeWhere((key) => matchesCurrentSubtree(key));
  }

  List<Map<String, dynamic>>? _getLoadedEntries(String key) {
    final entries = _loadedEntriesByPath.remove(key);
    if (entries == null) {
      return null;
    }
    _loadedEntriesByPath[key] = entries;
    return entries;
  }

  void _storeLoadedEntries(String key, List<Map<String, dynamic>> entries) {
    _loadedEntriesByPath.remove(key);
    _loadedEntriesByPath[key] = entries;
  }

  bool _entriesHaveTreeMetadata(List<Map<String, dynamic>> entries) {
    for (final entry in entries) {
      final parentTreeId = (entry['_parent_tree_id'] as String?)?.trim();
      if (parentTreeId != null && parentTreeId.isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  String? _extractParentTreeId(Map<String, dynamic> entry) {
    final parentTreeId = (entry['_parent_tree_id'] as String?)?.trim();
    if (parentTreeId == null || parentTreeId.isEmpty) {
      return null;
    }
    return parentTreeId;
  }

  String? _lookupParentTreeIdForEntry(
    String normalizedPath,
    Map<String, dynamic> entry,
  ) {
    final direct = _extractParentTreeId(entry);
    if (direct != null) {
      return direct;
    }

    final entries = _loadedEntriesByPath[_cacheKey(normalizedPath)];
    if (entries == null) {
      return null;
    }

    final targetName = entry['name'] as String?;
    if (targetName == null || targetName.isEmpty) {
      return null;
    }

    for (final loadedEntry in entries) {
      if ((loadedEntry['name'] as String?) != targetName) {
        continue;
      }
      return _extractParentTreeId(loadedEntry);
    }

    return null;
  }

  Future<String?> _resolveParentTreeIdForEntry(
    String normalizedPath,
    Map<String, dynamic> entry,
  ) async {
    final existing = _lookupParentTreeIdForEntry(normalizedPath, entry);
    if (existing != null) {
      return existing;
    }

    final key = _cacheKey(normalizedPath);
    final refresh = _metadataRefreshLoads[key];
    if (refresh == null) {
      return null;
    }

    _snapshotBrowserLog('openFile join metadata-refresh path=$normalizedPath');
    try {
      final refreshedEntries = await refresh;
      final targetName = entry['name'] as String?;
      if (targetName == null || targetName.isEmpty) {
        return null;
      }
      for (final refreshedEntry in refreshedEntries) {
        if ((refreshedEntry['name'] as String?) != targetName) {
          continue;
        }
        return _extractParentTreeId(refreshedEntry);
      }
    } catch (error) {
      _snapshotBrowserLog(
        'openFile metadata-refresh wait failed path=$normalizedPath error=$error',
      );
    }

    return null;
  }

  void _refreshDirectoryMetadataInBackground(
    String normalizedPath,
    List<Map<String, dynamic>> entries,
  ) {
    if (entries.isEmpty || _entriesHaveTreeMetadata(entries)) {
      return;
    }

    final key = _cacheKey(normalizedPath);
    if (!_metadataRefreshPaths.add(key)) {
      return;
    }

    final snapshotId = widget.snapshotID;
    final repositoryId = _repository.id;

    final refresh = Future<List<Map<String, dynamic>>>(() async {
      try {
        await _ensureConnected();
        if (_disposed || snapshotId != widget.snapshotID) {
          return const <Map<String, dynamic>>[];
        }

        final freshDirectory = await _ffiRepository.listDir(
          snapshotId,
          normalizedPath,
          widget.password,
        );
        final freshEntries = freshDirectory.entries;
        if (_disposed || snapshotId != widget.snapshotID) {
          return freshEntries;
        }

        await _dataStore.writeDirectoryEntries(
          repositoryId,
          snapshotId,
          normalizedPath,
          freshEntries,
          treeId: freshDirectory.treeId,
        );
        if (_disposed || snapshotId != widget.snapshotID) {
          return freshEntries;
        }

        _storeLoadedEntries(key, freshEntries);
        _snapshotBrowserLog(
          'loadDirectory metadata-refresh path=$normalizedPath entries=${freshEntries.length}',
        );
        if (mounted && _currentPath == normalizedPath) {
          setState(() {});
        }
        return freshEntries;
      } catch (error) {
        _snapshotBrowserLog(
          'loadDirectory metadata-refresh failed path=$normalizedPath error=$error',
        );
        rethrow;
      } finally {
        _metadataRefreshPaths.remove(key);
        _metadataRefreshLoads.remove(key);
      }
    });

    _metadataRefreshLoads[key] = refresh;
    unawaited(refresh.catchError((_) => const <Map<String, dynamic>>[]));
  }

  Future<List<Map<String, dynamic>>> _loadDirectory(
    String path, {
    bool forceRefresh = false,
  }) {
    if (_disposed) {
      return Future.value(const []);
    }

    final normalizedPath = _normalizePath(path);
    final key = _cacheKey(normalizedPath);

    if (forceRefresh) {
      _loadedEntriesByPath.remove(key);
      _inFlightLoads.remove(key);
      _loadErrors.remove(key);
    }

    final loadedEntries = _getLoadedEntries(key);
    if (loadedEntries != null) {
      _snapshotBrowserLog(
        'loadDirectory loaded path=$normalizedPath entries=${loadedEntries.length}',
      );
      return Future.value(loadedEntries);
    }

    final inFlight = _inFlightLoads[key];
    if (inFlight != null) {
      _snapshotBrowserLog(
        'loadDirectory joined in-flight path=$normalizedPath',
      );
      return inFlight;
    }

    final stopwatch = Stopwatch()..start();
    _snapshotBrowserLog('loadDirectory start path=$normalizedPath');

    _loadErrors.remove(key);
    _loadingPaths.add(key);
    if (mounted) {
      setState(() {});
    }

    final future =
        Future<List<Map<String, dynamic>>>(() async {
              if (!forceRefresh) {
                final storedEntries = await _dataStore.readDirectoryEntries(
                  _repository.id,
                  widget.snapshotID,
                  normalizedPath,
                );
                if (storedEntries != null) {
                  _refreshDirectoryMetadataInBackground(
                    normalizedPath,
                    storedEntries,
                  );
                  _snapshotBrowserLog(
                    'loadDirectory stored-data path=$normalizedPath entries=${storedEntries.length}',
                  );
                  return storedEntries;
                }
              } else {
                await _dataStore.removeDirectoryEntries(
                  _repository.id,
                  widget.snapshotID,
                  normalizedPath,
                );
              }

              await _ensureConnected();
              final directoryResult = await _ffiRepository.listDir(
                widget.snapshotID,
                normalizedPath,
                widget.password,
              );
              final entries = directoryResult.entries;
              await _dataStore.writeDirectoryEntries(
                _repository.id,
                widget.snapshotID,
                normalizedPath,
                entries,
                treeId: directoryResult.treeId,
              );
              return entries;
            })
            .then((entries) {
              if (_disposed) {
                return const <Map<String, dynamic>>[];
              }
              _storeLoadedEntries(key, entries);
              _loadingPaths.remove(key);
              _loadErrors.remove(key);
              _snapshotBrowserLog(
                'loadDirectory done path=$normalizedPath entries=${entries.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
              );
              if (mounted) {
                setState(() {});
              }
              return entries;
            })
            .catchError((error) {
              _loadErrors[key] = error;
              _loadingPaths.remove(key);
              _snapshotBrowserLog(
                'loadDirectory failed path=$normalizedPath elapsed=${stopwatch.elapsedMilliseconds}ms error=$error',
              );
              if (mounted) {
                setState(() {});
              }
              throw error;
            })
            .whenComplete(() {
              _inFlightLoads.remove(key);
            });

    _inFlightLoads[key] = future;
    return future;
  }

  bool _isFolderLoading(String fullPath) {
    return _loadingPaths.contains(_cacheKey(fullPath));
  }

  void _pushDir(String name) {
    final next = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    _searchQuery = '';
    _searchController.clear();

    if (mounted) {
      setState(() => _pathStack.add(next));
    }

    _loadDirectory(next).catchError((error) {
      if (!mounted) {
        return const <Map<String, dynamic>>[];
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback: 'Could not open that folder. Try again.',
            ),
          ),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () => _retryDirectoryLoad(next),
          ),
        ),
      );
      return const <Map<String, dynamic>>[];
    });
  }

  void _retryDirectoryLoad(String path) {
    _loadDirectory(
      path,
      forceRefresh: true,
    ).catchError((_) => const <Map<String, dynamic>>[]);
  }

  void _jumpToPath(String path) {
    final normalizedPath = _normalizePath(path);
    if (_currentPath == normalizedPath) {
      return;
    }

    final nextStack = <String>[_rootPath];
    final rootPrefix = _rootPath == '/' ? '/' : '$_rootPath/';
    if (normalizedPath != _rootPath && normalizedPath.startsWith(rootPrefix)) {
      var current = _rootPath == '/' ? '' : _rootPath;
      final relative = normalizedPath.substring(rootPrefix.length);
      for (final segment in relative.split('/').where((s) => s.isNotEmpty)) {
        current += '/$segment';
        nextStack.add(current);
      }
    }

    _searchQuery = '';
    _searchController.clear();
    if (mounted) {
      setState(() {
        _pathStack
          ..clear()
          ..addAll(nextStack);
      });
    }
    _loadDirectory(normalizedPath)
        .catchError((_) => const <Map<String, dynamic>>[]);
  }

  bool _onPop() {
    if (_pathStack.length > 1) {
      final parentPath = _pathStack[_pathStack.length - 2];
      _searchQuery = '';
      _searchController.clear();
      setState(() => _pathStack.removeLast());
      _loadDirectory(parentPath)
          .catchError((_) => const <Map<String, dynamic>>[]);
      return false;
    }
    return true;
  }

  Future<void> _openFile(
    String name,
    String fullPath,
    Map<String, dynamic> entry,
  ) async {
    if (_disposed) return;
    setState(() => _extracting.add(fullPath));
    ref.read(extractProgressControllerProvider.notifier).startPolling();

    // Show a loader dialog while extracting.
    final dismissDialog = showExtractingDialog(
      context,
      name,
      onCancel: _cancelExtract,
    );

    try {
      await _ensureConnected();
      if (_disposed) {
        dismissDialog();
        return;
      }
      final parentTreeId = await _resolveParentTreeIdForEntry(
        _currentPath,
        entry,
      );
      final localPath = await _ffiRepository.extractFileWithProgress(
        snapshotId: widget.snapshotID,
        filePath: fullPath,
        password: widget.password,
        parentTreeId: parentTreeId,
      );

      dismissDialog();
      if (!mounted) return;

      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
      if (_isImage(ext)) {
        await _showImagePreview(localPath, name);
      } else {
        final errorMessage = await openExtractedFile(localPath);
        if (errorMessage != null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                uiErrorMessage(
                  Exception(errorMessage),
                  fallback: 'The file was downloaded, but this device could not open it.',
                ),
              ),
              action: SnackBarAction(
                label: 'Retry',
                onPressed: () {
                  if (mounted) {
                    _openFile(name, fullPath, entry);
                  }
                },
              ),
            ),
          );
        }
      }
    } on Exception catch (error) {
      dismissDialog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback: 'Could not download that file. Check the connection and try again.',
            ),
          ),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () {
              if (mounted) {
                _openFile(name, fullPath, entry);
              }
            },
          ),
        ),
      );
    } finally {
      ref.read(extractProgressControllerProvider.notifier).stopPolling();
      if (mounted) {
        setState(() => _extracting.remove(fullPath));
      }
    }
  }

  bool _isImage(String ext) {
    return const {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'bmp',
      'heic',
      'svg',
    }.contains(ext);
  }

  /// Stops the running download; its call then fails as cancelled.
  Future<void> _cancelExtract() =>
      _ffiRepository.cancelOperation(EngineOperation.extract);

  Future<void> _ensureConnected() {
    if (_disposed) {
      return Future.value();
    }

    final repository = _repository;
    final effectiveRemote =
        SelectedRepositorySessionFacade.effectiveRemoteForRepository(
          repository,
        );
    final normalizedRemote = effectiveRemote.trim();
    final normalizedPath = repository.path.trim();
    if (_ffiRepository.isConnectedTo(normalizedRemote, normalizedPath)) {
      _snapshotBrowserLog(
        'ensureConnected cache-hit remote=$normalizedRemote path=$normalizedPath',
      );
      return Future.value();
    }

    final connectionKey = '$normalizedRemote|$normalizedPath';
    final inFlight = _connectFuture;
    if (inFlight != null && _connectKey == connectionKey) {
      _snapshotBrowserLog(
        'ensureConnected joined in-flight remote=$normalizedRemote path=$normalizedPath',
      );
      return inFlight;
    }

    final stopwatch = Stopwatch()..start();
    _snapshotBrowserLog(
      'ensureConnected start remote=$normalizedRemote path=$normalizedPath',
    );
    late final Future<void> future;
    future =
        (() async {
          try {
            final session = await _repositorySessionFacade.connectRepository(
              repository,
            );
            if (!_disposed) _ffiRepository = session.ffiRepository;
            _snapshotBrowserLog(
              'ensureConnected done remote=$normalizedRemote path=$normalizedPath elapsed=${stopwatch.elapsedMilliseconds}ms',
            );
          } on Object catch (error) {
            unawaited(_showReconnectDialogIfNeeded(error));
            rethrow;
          }
        })().whenComplete(() {
          if (identical(_connectFuture, future)) {
            _connectFuture = null;
            _connectKey = null;
          }
        });
    _connectFuture = future;
    _connectKey = connectionKey;
    return future;
  }

  Future<void> _showReconnectDialogIfNeeded(Object error) async {
    final reconnectLabel = _reconnectLabel();
    if (!mounted ||
        _disposed ||
        _reconnectDialogVisible ||
        _reconnectingAuth ||
        reconnectLabel == null ||
        error is! FfiException ||
        !error.isRemoteAuthExpired) {
      return;
    }

    _reconnectDialogVisible = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('Reconnect Cloud Account'),
            content: Text(
              'Cloud access for this backup has expired. Reconnect the account to keep browsing this version without leaving the current screen.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Not now'),
              ),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  unawaited(_startReconnectFlow());
                },
                icon: const QuietIcon('link'),
                label: Text(reconnectLabel),
              ),
            ],
          );
        },
      );
    } finally {
      _reconnectDialogVisible = false;
    }
  }

  String? _reconnectProvider() {
    final raw = _repository.rcloneConfig?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      switch ((decoded['type'] as String?)?.trim()) {
        case 'drive':
          return 'google';
        case 'onedrive':
          return 'onedrive';
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  String? _reconnectLabel() {
    switch (_reconnectProvider()) {
      case 'google':
        return 'Reconnect Google Drive';
      case 'onedrive':
        return 'Reconnect OneDrive';
      default:
        return null;
    }
  }

  Future<void> _startReconnectFlow() async {
    final reconnectProvider = _reconnectProvider();
    if (reconnectProvider == null || _reconnectingAuth) {
      return;
    }

    setState(() => _reconnectingAuth = true);
    try {
      final updatedRepository = await Navigator.of(context)
          .push<RepositoryConfig>(
            MaterialPageRoute(
              builder: (_) => SetupScreen(
                reconnectRepository: _repository,
                reconnectPassword: widget.password,
              ),
            ),
          );
      if (!mounted || updatedRepository == null) {
        return;
      }

      setState(() {
        _repository = updatedRepository;
      });
      _invalidateCurrentPathCache();
      await _loadDirectory(_currentPath, forceRefresh: true);
    } finally {
      if (mounted) {
        setState(() => _reconnectingAuth = false);
      }
    }
  }

  bool _isPathLoading(String path) {
    return _loadingPaths.contains(_cacheKey(path));
  }

  Widget _buildCurrentDirectoryBody() {
    final currentKey = _cacheKey(_currentPath);
    final loadedEntries = _getLoadedEntries(currentKey);
    if (loadedEntries != null) {
      return _buildDirectoryContent(loadedEntries);
    }

    final error = _loadErrors[currentKey];
    if (error != null) {
      return _buildDirectoryError(error);
    }

    if (!_isPathLoading(_currentPath)) {
      _loadDirectory(_currentPath)
          .catchError((_) => const <Map<String, dynamic>>[]);
    }
    return _buildDirectorySkeleton();
  }

  void _retryCurrentPath() {
    _invalidateCurrentPathCache();
    _loadDirectory(
      _currentPath,
      forceRefresh: true,
    ).catchError((_) => const <Map<String, dynamic>>[]);
    if (mounted) {
      setState(() {});
    }
  }

  // ── Multi-select helpers ──────────────────────────────────────────────

  void _toggleSelect(String fullPath) {
    setState(() {
      if (_selectedPaths.contains(fullPath)) {
        _selectedPaths.remove(fullPath);
        if (_selectedPaths.isEmpty) _selectMode = false;
      } else {
        _selectedPaths.add(fullPath);
      }
    });
  }

  void _enterSelectMode([String? fullPath]) {
    setState(() {
      _selectMode = true;
      if (fullPath != null) {
        _selectedPaths.add(fullPath);
      }
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
  }

  void _selectAll(List<Map<String, dynamic>> entries) {
    setState(() {
      for (final e in entries) {
        final name = e['name'] as String? ?? '';
        final type = e['type'] as String? ?? '';
        if (type != 'dir') {
          final fullPath = _currentPath == '/'
              ? '/$name'
              : '$_currentPath/$name';
          _selectedPaths.add(fullPath);
        }
      }
    });
  }

  Future<void> _extractSelected() async {
    if (_selectedPaths.isEmpty) return;
    final extractSupport = RepositoryCapabilities.operationsFor(_repository)
        .multiExtract;
    if (!extractSupport.isAvailable) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            extractSupport.unavailableReason ??
                RepositoryCapabilities.unsupportedMutationReason,
          ),
        ),
      );
      return;
    }
    setState(() => _extractingSelection = true);
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    try {
      await _ensureConnected();
      if (_disposed) return;
      // Start polling progress
      progressController.startPolling();
      final result = await _ffiRepository.extractSelection(
        snapshotId: widget.snapshotID,
        paths: _selectedPaths.toList(),
        password: widget.password,
      );
      final localPath = (result['local_path'] as String?)?.trim() ?? '';
      final archiveName = (result['archive_name'] as String?)?.trim();
      String? openError;
      if (localPath.isNotEmpty) {
        openError = await downloadExtractedFile(
          localPath,
          downloadName: archiveName,
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            openError ?? 'Prepared download for $_selectedFileCountLabel',
          ),
        ),
      );
      if (openError == null) {
        _exitSelectMode();
      }
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              e,
              fallback: 'Could not prepare the download. Check the connection and try again.',
            ),
          ),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () {
              if (mounted && !_extractingSelection) {
                _extractSelected();
              }
            },
          ),
        ),
      );
    } finally {
      progressController.stopPolling();
      if (mounted) setState(() => _extractingSelection = false);
    }
  }

  Future<void> _showImagePreview(String localPath, String name) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Theme.of(dialogContext).colorScheme.surface,
        insetPadding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.quietBodySm.copyWith(
                        color: context.quietInk,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: QuietIcon('x', size: 18, color: context.quietMuted),
                    onPressed: () => Navigator.of(dialogContext).maybePop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: InteractiveViewer(
                child: buildExtractedImagePreview(
                  localPath,
                  // Enough pixels for the screen and some zoom.
                  maxDimension:
                      (MediaQuery.sizeOf(dialogContext).longestSide *
                              MediaQuery.devicePixelRatioOf(dialogContext) *
                              1.5)
                          .round(),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  String _fmtSize(dynamic raw) {
    final bytes = (raw as num?)?.toInt() ?? 0;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String? _fmtEntryDate(Map<String, dynamic> entry) {
    final raw = entry['mtime'];
    if (raw is! String || raw.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed == null) return null;
    // Locale-formatted ("Nov 29, 2026"), not ISO.
    return MaterialLocalizations.of(context).formatMediumDate(parsed);
  }

  String _entrySubtitle(Map<String, dynamic> entry) {
    final type = entry['type'] as String? ?? 'file';
    final date = _fmtEntryDate(entry);
    if (type == 'dir') {
      return date == null ? 'Folder' : 'Folder · $date';
    }
    final size = _fmtSize(entry['size']);
    return date == null ? size : '$size · $date';
  }

  int _entrySize(Map<String, dynamic> entry) {
    return (entry['size'] as num?)?.toInt() ?? 0;
  }

  DateTime _entryModified(Map<String, dynamic> entry) {
    final raw = entry['mtime'];
    if (raw is! String) return DateTime.fromMillisecondsSinceEpoch(0);
    return DateTime.tryParse(raw) ?? DateTime.fromMillisecondsSinceEpoch(0);
  }

  // Memo for _sortedEntries. Entry lists are replaced, never mutated in place,
  // so identity plus sort option identifies a result. Without this, every
  // rebuild (selection taps, search keystrokes) re-sorted the whole folder.
  List<Map<String, dynamic>>? _sortMemoInput;
  SnapshotBrowserSortOption? _sortMemoOption;
  List<Map<String, dynamic>> _sortMemoResult = const [];

  List<Map<String, dynamic>> _sortedEntries(
    List<Map<String, dynamic>> entries,
  ) {
    final option = _sortOption;
    if (identical(entries, _sortMemoInput) && option == _sortMemoOption) {
      return _sortMemoResult;
    }

    // Compute each sort key once per entry (not once per comparison), and
    // only the keys the active option needs: parsing mtimes inside the
    // comparator cost two DateTime.tryParse calls per comparison.
    final needsTime =
        option == SnapshotBrowserSortOption.newest ||
        option == SnapshotBrowserSortOption.oldest;
    final needsSize =
        option == SnapshotBrowserSortOption.sizeAsc ||
        option == SnapshotBrowserSortOption.sizeDesc;
    final keyed = [
      for (final entry in entries)
        (
          entry: entry,
          isDir: (entry['type'] as String? ?? '') == 'dir',
          name: (entry['name'] as String? ?? '').toLowerCase(),
          size: needsSize ? _entrySize(entry) : 0,
          time: needsTime ? _entryModified(entry) : null,
        ),
    ];
    keyed.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      switch (option) {
        case SnapshotBrowserSortOption.nameAsc:
          return a.name.compareTo(b.name);
        case SnapshotBrowserSortOption.nameDesc:
          return b.name.compareTo(a.name);
        case SnapshotBrowserSortOption.newest:
          return b.time!.compareTo(a.time!);
        case SnapshotBrowserSortOption.oldest:
          return a.time!.compareTo(b.time!);
        case SnapshotBrowserSortOption.sizeAsc:
          final bySize = a.size.compareTo(b.size);
          return bySize != 0 ? bySize : a.name.compareTo(b.name);
        case SnapshotBrowserSortOption.sizeDesc:
          final bySize = b.size.compareTo(a.size);
          return bySize != 0 ? bySize : a.name.compareTo(b.name);
      }
    });

    _sortMemoInput = entries;
    _sortMemoOption = option;
    return _sortMemoResult = [for (final item in keyed) item.entry];
  }

  String _sortLabel(SnapshotBrowserSortOption option) {
    switch (option) {
      case SnapshotBrowserSortOption.nameAsc:
        return 'Name A-Z';
      case SnapshotBrowserSortOption.nameDesc:
        return 'Name Z-A';
      case SnapshotBrowserSortOption.newest:
        return 'Newest first';
      case SnapshotBrowserSortOption.oldest:
        return 'Oldest first';
      case SnapshotBrowserSortOption.sizeAsc:
        return 'Size small-large';
      case SnapshotBrowserSortOption.sizeDesc:
        return 'Size large-small';
    }
  }

  Widget _buildConsumerHeader(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Files', style: context.quietDisplay),
              if (widget.headerSubtitle != null) ...[
                const SizedBox(height: 6),
                Text(widget.headerSubtitle!, style: context.quietBodySm),
              ],
            ],
          ),
        ),
        if (widget.onChangeVersion != null)
          QuietLink(
            label: widget.changeVersionLabel,
            onTap: widget.onChangeVersion,
          ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'View, sort and filter',
          onPressed: _showFilesMenu,
          icon: const QuietIcon('ellipsis'),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Future<void> _showFilesMenu() async {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    var layout = _layout;
    var sort = _sortOption;
    var filter = _typeFilter;
    final result = await showModalBottomSheet<_FilesMenuSelection>(
      context: context,
      // Above the floating tab bar, not inside the tab navigator.
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.quietCanvas,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, sheetSetState) {
            Widget section(String label) => Padding(
              padding: const EdgeInsets.only(top: 18, bottom: 4),
              child: Text(
                label.toUpperCase(),
                style: context.quietHint.copyWith(
                  fontFamily: 'JetBrains Mono',
                  letterSpacing: 0.9,
                ),
              ),
            );
            Widget option(
              String label, {
              required bool selected,
              required VoidCallback? onTap,
              String? note,
            }) {
              return InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: context.quietBodySm.copyWith(
                            color: onTap == null
                                ? context.quietFaint
                                : context.quietInk,
                          ),
                        ),
                      ),
                      if (note != null) Text(note, style: context.quietHint),
                      if (selected) ...[
                        const SizedBox(width: 8),
                        QuietIcon('check', size: 18, color: context.quietInk),
                      ],
                    ],
                  ),
                ),
              );
            }

            return SafeArea(
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.82,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  children: [
                    Text(
                      'View & sort',
                      style: context.quietTitle.copyWith(fontSize: 20),
                    ),
                    section('View'),
                    option(
                      'Mosaic',
                      selected: layout == FilesLayout.mosaic,
                      onTap: () =>
                          sheetSetState(() => layout = FilesLayout.mosaic),
                    ),
                    option(
                      'List',
                      selected: layout == FilesLayout.list,
                      onTap: () =>
                          sheetSetState(() => layout = FilesLayout.list),
                    ),
                    option(
                      'Gallery',
                      selected: layout == FilesLayout.gallery,
                      onTap: () =>
                          sheetSetState(() => layout = FilesLayout.gallery),
                    ),
                    option(
                      'Columns',
                      selected: layout == FilesLayout.columns,
                      note: wide ? null : 'Desktop only',
                      onTap: wide
                          ? () => sheetSetState(
                              () => layout = FilesLayout.columns,
                            )
                          : null,
                    ),
                    section('Sort'),
                    for (final value in SnapshotBrowserSortOption.values)
                      option(
                        _sortLabel(value),
                        selected: sort == value,
                        onTap: () => sheetSetState(() => sort = value),
                      ),
                    section('Filter'),
                    for (final value in [
                      FileTypeFilter.all,
                      FileTypeFilter.photos,
                      FileTypeFilter.documents,
                      FileTypeFilter.audio,
                      FileTypeFilter.video,
                    ])
                      option(
                        switch (value) {
                          FileTypeFilter.all => 'All files',
                          FileTypeFilter.photos => 'Photos',
                          FileTypeFilter.documents => 'Documents',
                          FileTypeFilter.audio => 'Audio',
                          FileTypeFilter.video => 'Video',
                          FileTypeFilter.other => 'Other',
                        },
                        selected: filter == value,
                        onTap: () => sheetSetState(() => filter = value),
                      ),
                    const SizedBox(height: 18),
                    QuietPrimaryButton(
                      label: 'Apply',
                      onPressed: () => Navigator.of(sheetContext).pop(
                        _FilesMenuSelection(
                          layout: layout,
                          sort: sort,
                          filter: filter,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (result == null || !mounted) return;
    setState(() {
      _layout = result.layout;
      _sortOption = result.sort;
      _typeFilter = result.filter;
    });
  }

  Widget _buildSearchField() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: TextField(
        controller: _searchController,
        onChanged: (value) {
          setState(() => _searchQuery = value.trim().toLowerCase());
        },
        style: context.quietBodySm,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search this folder',
          hintStyle: context.quietHint,
          prefixIcon: QuietIcon('search', size: 18, color: context.quietFaint),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                  icon: QuietIcon('x', size: 17, color: context.quietMuted),
                ),
          filled: true,
          fillColor: context.quietInk.withValues(alpha: 0.04),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: context.quietHair),
          ),
        ),
      ),
    );
  }

  Widget _buildPathRow() {
    final rootPrefix = _rootPath == '/' ? '/' : '$_rootPath/';
    final segments = _currentPath == _rootPath
        ? const <String>[]
        : _currentPath
              .substring(
                _currentPath.startsWith(rootPrefix) ? rootPrefix.length : 0,
              )
              .split('/')
              .where((segment) => segment.isNotEmpty)
              .toList();
    final rootBase = _rootPath == '/' ? '' : _rootPath;
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _PathSegment(
                    label: _rootPath == '/'
                        ? '/'
                        : friendlyFolderName(_rootPath),
                    onTap: _pathStack.length > 1
                        ? () => _jumpToPath(_rootPath)
                        : null,
                  ),
                  for (var index = 0; index < segments.length; index++) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: QuietGlyph(
                        'chevron-right',
                        size: 13,
                        color: context.quietFaint,
                      ),
                    ),
                    _PathSegment(
                      label: segments[index],
                      onTap: index == segments.length - 1
                          ? null
                          : () => _jumpToPath(
                              '$rootBase/${segments.take(index + 1).join('/')}',
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildListTile(
    Map<String, dynamic> entry, {
    required bool compact,
    required bool isLast,
  }) {
    final name = entry['name'] as String? ?? '';
    final type = entry['type'] as String? ?? 'file';
    final fullPath = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    final isExtracting = _extracting.contains(fullPath);
    final isFolderLoading = type == 'dir' && _isFolderLoading(fullPath);
    final isSelected = _selectMode && _selectedPaths.contains(fullPath);
    final isFile = type != 'dir';

    final tile = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isExtracting
            ? null
            : _selectMode
            ? () {
                if (isFile) {
                  _toggleSelect(fullPath);
                } else {
                  _pushDir(name);
                }
              }
            : () {
                if (type == 'dir') {
                  _pushDir(name);
                } else {
                  _openFile(name, fullPath, entry);
                }
              },
        onLongPress: isExtracting || type == 'dir'
            ? null
            : () {
                if (!_selectMode) {
                  _enterSelectMode(fullPath);
                }
              },
        child: Container(
          constraints: BoxConstraints(minHeight: compact ? 48 : 56),
          padding: EdgeInsets.symmetric(vertical: compact ? 9 : 13),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: context.quietHair),
              bottom: isLast
                  ? BorderSide(color: context.quietHair)
                  : BorderSide.none,
            ),
          ),
          child: Row(
            children: [
              if (_selectMode && isFile)
                SizedBox(
                  width: 32,
                  child: Checkbox(
                    value: isSelected,
                    onChanged: (_) => _toggleSelect(fullPath),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                )
              else
                SizedBox(
                  width: 52,
                  height: 52,
                  child: isFolderLoading
                      ? const _TileTrailingSkeleton()
                      : _buildPreviewBox(entry, height: 52, tiny: true),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.quietTitleSm.copyWith(
                        fontSize: compact ? 14.5 : 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (isFolderLoading)
                      const _TileSkeletonLines(compact: true)
                    else
                      Text(
                        _entrySubtitle(entry),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.quietBodySm.copyWith(fontSize: 12.5),
                      ),
                  ],
                ),
              ),
              // Room for the ⋯ button, which sits outside the merged row
              // semantics so screen readers can reach it.
              if (!_selectMode)
                const SizedBox(width: 52)
              else if (!isFile) ...[
                const SizedBox(width: 8),
                QuietGlyph(
                  'chevron-right',
                  size: 15,
                  color: context.quietFaint,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    final row = MergeSemantics(
      child: Semantics(checked: isFile ? isSelected : null, child: tile),
    );
    if (_selectMode) return row;
    return Stack(
      children: [
        row,
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          child: Center(
            child: _entryMenuButton(entry, fullPath, compact: true),
          ),
        ),
      ],
    );
  }

  Widget _buildDirectoryError(Object error) {
    final cs = Theme.of(context).colorScheme;
    final canReconnect =
        error is FfiException &&
        error.isRemoteAuthExpired &&
        _reconnectLabel() != null;
    final reconnectLabel = _reconnectLabel();
    final friendlyMessage = uiErrorMessage(
      error,
      fallback: 'This version could not be loaded. Check the connection and try again.',
    );

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: AccessibleStatus(
          message: 'Could not open this folder. $friendlyMessage',
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                QuietGlyph('cloud', size: 20, color: cs.error),
                const SizedBox(height: 20),
                Text(
                  "Couldn't open this folder",
                  style: context.quietTitle.copyWith(fontSize: 18),
                ),
                const SizedBox(height: 8),
                Text(friendlyMessage, style: context.quietBodySm),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 20,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (canReconnect)
                      FilledButton.icon(
                        onPressed: _reconnectingAuth
                            ? null
                            : _startReconnectFlow,
                        icon: _reconnectingAuth
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  semanticsLabel: 'Reconnecting account',
                                ),
                              )
                            : const QuietIcon('link', size: 18),
                        label: Text(
                          _reconnectingAuth
                              ? 'Reconnecting...'
                              : reconnectLabel!,
                        ),
                      ),
                    QuietLink(label: 'Retry', onTap: _retryCurrentPath),
                  ],
                ),
                const SizedBox(height: 12),
                Theme(
                  data: Theme.of(context)
                      .copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    title: Text('Details', style: context.quietHint),
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        '$error',
                        style: context.quietHint.copyWith(height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _extensionOf(Map<String, dynamic> entry) {
    final name = entry['name'] as String? ?? '';
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  bool _isImageEntry(Map<String, dynamic> entry) {
    return const {
      'png',
      'jpg',
      'jpeg',
      'gif',
      'webp',
      'heic',
      'heif',
      'bmp',
      'tif',
      'tiff',
    }.contains(_extensionOf(entry));
  }

  String _typeLabel(Map<String, dynamic> entry) {
    if ((entry['type'] as String? ?? '') == 'dir') return 'DIR';
    final ext = _extensionOf(entry);
    if (ext.isEmpty) return 'FILE';
    return ext.length > 4
        ? ext.substring(0, 4).toUpperCase()
        : ext.toUpperCase();
  }

  Color _typeColor(Map<String, dynamic> entry) {
    if ((entry['type'] as String? ?? '') == 'dir') {
      return const Color(0xFFE0A33A);
    }
    final ext = _extensionOf(entry);
    if (const {'pdf'}.contains(ext)) return const Color(0xFFE4573D);
    if (const {
      'png',
      'jpg',
      'jpeg',
      'gif',
      'webp',
      'heic',
      'heif',
      'bmp',
      'tif',
      'tiff',
    }.contains(ext)) {
      return const Color(0xFF4EA8DE);
    }
    if (const {'mp4', 'mov', 'mkv', 'avi', 'webm', 'm4v'}.contains(ext)) {
      return const Color(0xFF9B7EDE);
    }
    if (const {'mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a'}.contains(ext)) {
      return const Color(0xFFE7A93C);
    }
    if (const {'zip', 'tar', 'gz', 'bz2', 'xz', '7z', 'rar'}.contains(ext)) {
      return const Color(0xFF3FA68C);
    }
    if (const {
      'py',
      'dart',
      'js',
      'ts',
      'go',
      'rs',
      'sh',
      'json',
      'yaml',
      'yml',
      'toml',
    }.contains(ext)) {
      return const Color(0xFF6FBF73);
    }
    return const Color(0xFF8A94A6);
  }

  bool _matchesFilter(Map<String, dynamic> entry) {
    if (_typeFilter == FileTypeFilter.all) return true;
    if ((entry['type'] as String? ?? '') == 'dir') return false;
    final ext = _extensionOf(entry);
    return switch (_typeFilter) {
      FileTypeFilter.all => true,
      FileTypeFilter.photos => const {
        'png',
        'jpg',
        'jpeg',
        'gif',
        'webp',
        'heic',
        'heif',
        'bmp',
        'tif',
        'tiff',
      }.contains(ext),
      FileTypeFilter.documents => const {
        'pdf',
        'doc',
        'docx',
        'txt',
        'md',
        'rtf',
        'pages',
        'key',
        'ppt',
        'pptx',
        'xls',
        'xlsx',
        'csv',
        'json',
        'xml',
      }.contains(ext),
      FileTypeFilter.audio => const {
        'mp3',
        'wav',
        'flac',
        'aac',
        'ogg',
        'm4a',
      }.contains(ext),
      FileTypeFilter.video => const {
        'mp4',
        'mov',
        'mkv',
        'avi',
        'webm',
        'm4v',
      }.contains(ext),
      FileTypeFilter.other => !const {
        'png',
        'jpg',
        'jpeg',
        'gif',
        'webp',
        'heic',
        'heif',
        'bmp',
        'tif',
        'tiff',
        'pdf',
        'doc',
        'docx',
        'txt',
        'md',
        'rtf',
        'pages',
        'key',
        'ppt',
        'pptx',
        'xls',
        'xlsx',
        'csv',
        'json',
        'xml',
        'mp3',
        'wav',
        'flac',
        'aac',
        'ogg',
        'm4a',
        'mp4',
        'mov',
        'mkv',
        'avi',
        'webm',
        'm4v',
      }.contains(ext),
    };
  }

  Future<Uint8List?>? _thumbnailFor(Map<String, dynamic> entry) {
    if (kIsWeb || !_isImageEntry(entry)) return null;
    final name = entry['name'] as String? ?? '';
    final fullPath = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    final size = (entry['size'] as num?)?.toInt() ?? 0;
    // Bigger images were downloaded in full and then not shown.
    if (size <= 0 || size > _maxThumbnailBytes) return null;
    final key = '${widget.snapshotID}|$fullPath';
    // Least recently used first. A fixed cap of 12 used to stop thumbnails
    // for the rest of the session once 12 images had been seen.
    final existing = _thumbFutures.remove(key);
    if (existing != null) return _thumbFutures[key] = existing;
    if (_thumbFutures.length >= _maxThumbnailsKept) {
      _thumbFutures.remove(_thumbFutures.keys.first);
    }
    return _thumbFutures[key] = _loadThumbnail(fullPath);
  }

  Future<Uint8List?> _loadThumbnail(String fullPath) async {
    while (_thumbnailLoads >= _maxThumbnailLoads) {
      final turn = Completer<void>();
      _thumbnailWaiters.add(turn);
      await turn.future;
      if (_disposed) return null;
    }
    _thumbnailLoads++;
    try {
      await _ensureConnected();
      final localPath = await _ffiRepository.extractFile(
        widget.snapshotID,
        fullPath,
        widget.password,
      );
      return await loadThumbnailBytes(localPath);
    } on Object {
      return null;
    } finally {
      _thumbnailLoads--;
      // Newest first: the cards on screen now asked last; ones scrolled
      // past wait.
      if (_thumbnailWaiters.isNotEmpty) {
        _thumbnailWaiters.removeLast().complete();
      }
    }
  }

  Widget _buildPreviewBox(
    Map<String, dynamic> entry, {
    required double height,
    bool tiny = false,
  }) {
    final thumb = _thumbnailFor(entry);
    Widget fallback = _typePreview(entry, tiny: tiny);
    if (thumb != null) {
      fallback = FutureBuilder<Uint8List?>(
        future: thumb,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null) return _typePreview(entry, tiny: tiny);
          return LayoutBuilder(
            builder: (context, constraints) {
              final side = constraints.maxWidth.isFinite
                  ? (constraints.maxWidth > height
                        ? constraints.maxWidth
                        : height)
                  : height;
              // Decode at tile size (2x covers a 2:1 photo cropped to the
              // tile), not the camera's full resolution.
              final maxDimension =
                  (side * MediaQuery.devicePixelRatioOf(context) * 2).round();
              return Image(
                image: boundedImage(MemoryImage(bytes), maxDimension),
                fit: BoxFit.cover,
                width: double.infinity,
                height: height,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _typePreview(entry, tiny: tiny),
              );
            },
          );
        },
      );
    }
    final typeLabel = (entry['type'] as String? ?? '') == 'dir'
        ? 'Folder'
        : (_extensionOf(entry).isEmpty ? 'File' : '${_typeLabel(entry)} file');
    return Semantics(
      label: typeLabel,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tiny ? 10 : 0),
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              fallback,
              if (!tiny)
                Positioned(left: 10, top: 10, child: _typeBadge(entry)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _typeBadge(Map<String, dynamic> entry, {bool small = false}) {
    final size = small ? 18.0 : 28.0;
    final radius = small ? 5.0 : 8.0;
    if ((entry['type'] as String? ?? '') == 'dir') {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFFE0A33A).withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: QuietIcon(
          'folder',
          size: small ? 11 : 16,
          color: context.quietMuted,
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: _typeColor(entry),
        borderRadius: BorderRadius.circular(small ? 4 : 6),
      ),
    );
  }

  Widget _typePreview(Map<String, dynamic> entry, {bool tiny = false}) {
    final isDir = (entry['type'] as String? ?? '') == 'dir';
    final ext = _extensionOf(entry);
    if (isDir) {
      return ColoredBox(
        color: _previewTint(context, const Color(0xFF151515)),
        child: Center(
          child: QuietIcon(
            'folder',
            size: tiny ? 22 : 42,
            color: context.quietMuted,
          ),
        ),
      );
    }
    if (const {'pdf', 'doc', 'docx', 'txt', 'md', 'rtf', 'csv'}.contains(ext)) {
      return _paperPreview(tiny: tiny);
    }
    if (const {'mp4', 'mov', 'mkv', 'avi', 'webm', 'm4v'}.contains(ext)) {
      return _videoPreview(tiny: tiny);
    }
    if (const {'mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a'}.contains(ext)) {
      return _audioPreview(tiny: tiny);
    }
    if (const {'zip', 'tar', 'gz', 'bz2', 'xz', '7z', 'rar'}.contains(ext)) {
      return _archivePreview(tiny: tiny);
    }
    if (const {
      'py',
      'dart',
      'js',
      'ts',
      'go',
      'rs',
      'sh',
      'json',
      'yaml',
      'yml',
      'toml',
    }.contains(ext)) {
      return _codePreview(tiny: tiny);
    }
    if (_isImageEntry(entry)) {
      return ColoredBox(
        color: _previewTint(context, const Color(0xFF202020)),
        child: Center(
          child: QuietIcon(
            'image',
            size: tiny ? 22 : 42,
            color: context.quietMuted,
          ),
        ),
      );
    }
    return ColoredBox(
      color: _previewTint(context, const Color(0xFF181818)),
      child: Center(
        child: QuietIcon(
          'file',
          size: tiny ? 22 : 42,
          color: context.quietMuted,
        ),
      ),
    );
  }

  Widget _paperPreview({required bool tiny}) {
    return Container(
      color: const Color(0xFFE6E2D8),
      padding: EdgeInsets.all(tiny ? 7 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(height: tiny ? 4 : 20, color: const Color(0xFF2D2B27)),
          SizedBox(height: tiny ? 5 : 16),
          for (var i = 0; i < (tiny ? 4 : 7); i++) ...[
            Container(
              height: tiny ? 2 : 4,
              width: (tiny ? 26 : 120) - i * (tiny ? 2 : 7),
              color: const Color(0xFF77736A),
            ),
            SizedBox(height: tiny ? 3 : 9),
          ],
        ],
      ),
    );
  }

  Widget _videoPreview({required bool tiny}) {
    return Container(
      color: _previewTint(context, const Color(0xFF181322)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  _previewTint(context, const Color(0xFF22172F)),
                  _previewTint(context, const Color(0xFF0E0D14)),
                ],
              ),
            ),
          ),
          Center(
            child: Container(
              width: tiny ? 22 : 42,
              height: tiny ? 22 : 42,
              decoration: const BoxDecoration(
                color: Color(0x99000000),
                shape: BoxShape.circle,
              ),
              child: QuietIcon(
                'play',
                size: tiny ? 14 : 26,
                color: context.quietMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _audioPreview({required bool tiny}) {
    return Container(
      color: _previewTint(context, const Color(0xFF1C1510)),
      padding: EdgeInsets.symmetric(horizontal: tiny ? 6 : 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (var i = 0; i < (tiny ? 7 : 16); i++) ...[
            Expanded(
              child: Container(
                height: (tiny ? 8 : 30) + (i % 4) * (tiny ? 3 : 12),
                decoration: BoxDecoration(
                  color: context.quietFaint,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(width: 3),
          ],
        ],
      ),
    );
  }

  Widget _archivePreview({required bool tiny}) {
    return Container(
      color: _previewTint(context, const Color(0xFF141C1A)),
      child: Center(
        child: QuietIcon(
          'folder-archive',
          size: tiny ? 22 : 42,
          color: context.quietMuted,
        ),
      ),
    );
  }

  Widget _codePreview({required bool tiny}) {
    return Container(
      color: _previewTint(context, const Color(0xFF10140F)),
      padding: EdgeInsets.all(tiny ? 7 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < (tiny ? 4 : 8); i++) ...[
            Container(
              height: tiny ? 2 : 4,
              width: (tiny ? 26 : 130) - (i % 3) * (tiny ? 4 : 20),
              color: const Color(0xFF6FBF73)
                  .withValues(alpha: i.isEven ? 0.75 : 0.35),
            ),
            SizedBox(height: tiny ? 3 : 9),
          ],
        ],
      ),
    );
  }

  Widget _entryMenuButton(
    Map<String, dynamic> entry,
    String fullPath, {
    bool compact = false,
  }) {
    final name = entry['name'] as String? ?? '';
    // 48 px hit box (WCAG 2.5.8); the glyph keeps its small visual size.
    return IconButton(
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      padding: EdgeInsets.zero,
      tooltip: name.isEmpty ? 'More actions' : 'More actions for $name',
      onPressed: () => _showEntryActions(entry, fullPath),
      icon: QuietIcon(
        'ellipsis',
        size: compact ? 18 : 16,
        color: context.quietMuted,
      ),
    );
  }

  Future<void> _showEntryActions(
    Map<String, dynamic> entry,
    String fullPath,
  ) async {
    final name = entry['name'] as String? ?? '';
    final isDir = (entry['type'] as String? ?? '') == 'dir';
    await showModalBottomSheet<void>(
      context: context,
      // Above the floating tab bar, not inside the tab navigator.
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: context.quietCanvas,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: context.quietTitle.copyWith(fontSize: 18),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isDir ? 'Folder' : _entrySubtitle(entry),
                    style: context.quietHint,
                  ),
                ],
              ),
            ),
            _actionRow('Open', () {
              Navigator.pop(sheetContext);
              if (isDir) {
                _pushDir(name);
              } else {
                _openFile(name, fullPath, entry);
              }
            }),
            if (!kIsWeb)
              _actionRow(isDir ? 'Share folder' : 'Share', () {
                Navigator.pop(sheetContext);
                if (isDir) {
                  _shareFolder(name, fullPath, entry);
                } else {
                  _shareFile(name, fullPath, entry);
                }
              }),
            _actionRow('Recover this version', () {
              Navigator.pop(sheetContext);
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RestoreScreen(
                    repository: widget.repository,
                    initialSnapshotId: widget.snapshotID,
                  ),
                ),
              );
            }),
            _actionRow('Details', () {
              Navigator.pop(sheetContext);
              showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(name),
                  content: Text(
                    '${isDir ? 'Folder' : _entrySubtitle(entry)}\n$fullPath',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // Actions, not navigation: ink text, no chevron, one button per row.
  Widget _actionRow(String label, VoidCallback onTap) {
    return quietTappable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: context.quietBody.copyWith(color: context.quietInk),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _shareFile(
    String name,
    String fullPath,
    Map<String, dynamic> entry,
  ) async {
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sharing works in the desktop and mobile apps.'),
        ),
      );
      return;
    }
    setState(() => _extracting.add(fullPath));
    ref.read(extractProgressControllerProvider.notifier).startPolling();
    final dismiss = showExtractingDialog(
      context,
      name,
      onCancel: _cancelExtract,
    );

    try {
      await _ensureConnected();
      final parentTreeId = await _resolveParentTreeIdForEntry(
        _currentPath,
        entry,
      );
      final localPath = await _ffiRepository.extractFileWithProgress(
        snapshotId: widget.snapshotID,
        filePath: fullPath,
        password: widget.password,
        parentTreeId: parentTreeId,
      );
      final bytes = await readExtractedFileBytes(localPath);
      dismiss();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ShareFileScreen(
            initialName: name,
            initialBytes: bytes,
            snapshotId: widget.snapshotID,
            filePath: fullPath,
          ),
        ),
      );
    } on Object catch (error) {
      dismiss();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback: 'Could not prepare file for sharing.',
            ),
          ),
        ),
      );
    } finally {
      ref.read(extractProgressControllerProvider.notifier).stopPolling();
      if (mounted) setState(() => _extracting.remove(fullPath));
    }
  }

  Future<void> _shareFolder(
    String name,
    String fullPath,
    Map<String, dynamic> entry,
  ) async {
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sharing works in the desktop and mobile apps.'),
        ),
      );
      return;
    }
    setState(() => _extracting.add(fullPath));
    ref.read(extractProgressControllerProvider.notifier).startPolling();
    final dismiss = showExtractingDialog(
      context,
      '$name.zip',
      onCancel: _cancelExtract,
    );

    try {
      await _ensureConnected();
      final parentTreeId = await _resolveParentTreeIdForEntry(
        _currentPath,
        entry,
      );
      final localPath = await _ffiRepository.extractFileWithProgress(
        snapshotId: widget.snapshotID,
        filePath: fullPath,
        password: widget.password,
        parentTreeId: parentTreeId,
      );
      final bytes = await zipExtractedFolder(
        localPath,
        archiveName: '$name.zip',
      );
      dismiss();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ShareFileScreen(
            initialName: '$name.zip',
            initialBytes: bytes,
            snapshotId: widget.snapshotID,
            filePath: fullPath,
          ),
        ),
      );
    } on Object catch (error) {
      dismiss();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback: 'The folder could not be prepared for sharing.',
            ),
          ),
        ),
      );
    } finally {
      ref.read(extractProgressControllerProvider.notifier).stopPolling();
      if (mounted) setState(() => _extracting.remove(fullPath));
    }
  }

  Widget _buildFileCard(
    Map<String, dynamic> entry, {
    required double height,
    bool hero = false,
  }) {
    final name = entry['name'] as String? ?? '';
    final isDir = (entry['type'] as String? ?? '') == 'dir';
    final previewHeight = height - (hero ? 52 : 46);
    // One labelled button for the card; its ⋯ menu stays a separate button.
    return Semantics(
      container: true,
      button: true,
      label: '${isDir ? 'Folder' : 'File'} $name, ${_entrySubtitle(entry)}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () =>
              isDir ? _pushDir(name) : _openFile(name, _fullPath(name), entry),
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                context.quietInk.withValues(alpha: 0.04),
                context.quietCanvas,
              ),
              border: Border.all(color: context.quietHair),
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeSemantics(
                        child: _buildPreviewBox(entry, height: previewHeight),
                      ),
                      if (!_selectMode)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: _entryMenuButton(entry, _fullPath(name)),
                        ),
                    ],
                  ),
                ),
                ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.quietTitleSm.copyWith(fontSize: 12.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _entrySubtitle(entry),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.quietHint,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _fullPath(String name) =>
      _currentPath == '/' ? '/$name' : '$_currentPath/$name';

  Widget _buildMosaic(List<Map<String, dynamic>> entries) {
    double cardHeight(Map<String, dynamic> entry) =>
        _isImageEntry(entry) ||
            const {
              'mp4',
              'mov',
              'mkv',
              'avi',
              'webm',
              'm4v',
            }.contains(_extensionOf(entry))
        ? 146
        : 112;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth - 10) / 2;
        final rows = entries.length ~/ 2; // pairs after the hero card
        // Built lazily, a row of two at a time: a folder can hold thousands
        // of files, and building every card also started a thumbnail
        // download for every photo in it, on screen or not.
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: 1 + rows,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _buildFileCard(entries.first, height: 176, hero: true);
            }
            final first = 1 + (index - 1) * 2;
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in entries.skip(first).take(2)) ...[
                    if (entry != entries[first]) const SizedBox(width: 10),
                    SizedBox(
                      width: cardWidth,
                      child: _buildFileCard(entry, height: cardHeight(entry)),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildGallery(List<Map<String, dynamic>> entries) {
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) =>
          _buildFileCard(entries[index], height: 232, hero: true),
    );
  }

  Widget _buildColumns(List<Map<String, dynamic>> entries) {
    final selected = _selectedEntry == null
        ? entries.first
        : entries.firstWhere(
            (entry) => entry['name'] == _selectedEntry!['name'],
            orElse: () => entries.first,
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              final active = entry['name'] == selected['name'];
              return Material(
                color: active
                    ? context.quietInk.withValues(alpha: 0.05)
                    : Colors.transparent,
                child: InkWell(
                  onTap: () => setState(() => _selectedEntry = entry),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 40,
                          height: 40,
                          child: _buildPreviewBox(
                            entry,
                            height: 40,
                            tiny: true,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry['name'] as String? ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.quietTitleSm.copyWith(
                                  fontSize: 11.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _entrySubtitle(entry),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.quietHint,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        _typeBadge(entry),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: context.quietHair),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _buildPreviewBox(selected, height: 260),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  selected['name'] as String? ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.quietTitle,
                ),
                const SizedBox(height: 3),
                Text(_entrySubtitle(selected), style: context.quietHint),
                const SizedBox(height: 12),
                QuietPrimaryButton(
                  label: (selected['type'] as String? ?? '') == 'dir'
                      ? 'Open folder'
                      : 'Recover file',
                  onPressed: () {
                    final name = selected['name'] as String? ?? '';
                    if ((selected['type'] as String? ?? '') == 'dir') {
                      _pushDir(name);
                    } else {
                      _openFile(name, _fullPath(name), selected);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDirectoryContent(List<Map<String, dynamic>> entries) {
    if (entries.isEmpty) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: const QuietEmptyState(
            title: 'This folder is empty',
            body: 'Nothing was backed up from this location.',
          ),
        ),
      );
    }

    var sorted = _sortedEntries(entries);
    if (_searchQuery.isNotEmpty) {
      sorted = sorted
          .where(
            (entry) => (entry['name'] as String? ?? '').toLowerCase().contains(
              _searchQuery,
            ),
          )
          .toList();
      if (sorted.isEmpty) {
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: const QuietEmptyState(
              title: 'No files match',
              body: 'Try a different name or clear the search.',
            ),
          ),
        );
      }
    }

    var visible = sorted.where(_matchesFilter).toList();
    if (visible.isEmpty) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: QuietEmptyState(
            title: 'No files match',
            body: _typeFilter == FileTypeFilter.all
                ? 'Try a different name or clear the search.'
                : 'Try another filter or clear the search.',
          ),
        ),
      );
    }
    if (_typeFilter != FileTypeFilter.all && _isImageEntry(visible.first)) {
      // Keep the selected entry valid when a filter hides it.
      _selectedEntry = null;
    }
    switch (_layout) {
      case FilesLayout.mosaic:
        return _buildMosaic(visible);
      case FilesLayout.list:
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: visible.length,
          itemBuilder: (context, index) => _buildListTile(
            visible[index],
            compact: false,
            isLast: index == visible.length - 1,
          ),
        );
      case FilesLayout.gallery:
        return _buildGallery(visible);
      case FilesLayout.columns:
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 760) {
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: visible.length,
                itemBuilder: (context, index) => _buildListTile(
                  visible[index],
                  compact: false,
                  isLast: index == visible.length - 1,
                ),
              );
            }
            return _buildColumns(visible);
          },
        );
    }
  }

  Widget _buildDirectorySkeleton() {
    switch (_layout) {
      case FilesLayout.mosaic:
      case FilesLayout.gallery:
        return GridView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            mainAxisExtent: 146,
          ),
          itemCount: 8,
          itemBuilder: (_, _) => const _DirectoryGridSkeleton(),
        );
      case FilesLayout.list:
      case FilesLayout.columns:
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: 8,
          itemBuilder: (_, _) => const _DirectoryListSkeleton(compact: false),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Gather current entries for "select all"
    final currentEntries = _getLoadedEntries(_cacheKey(_currentPath));
    final hasSelectableFiles =
        currentEntries?.any(
          (entry) => (entry['type'] as String? ?? '') != 'dir',
        ) ??
        false;

    return PopScope(
      canPop: _pathStack.length <= 1 && !_selectMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_selectMode) {
            _exitSelectMode();
          } else {
            _onPop();
          }
        }
      },
      child: QuietPage(
        maxWidth: widget.consumerMode ? 880 : 1040,
        vertical: 40,
        scrollable: false,
        // Only the selection bar shows extract progress, which updates every
        // 300 ms; watch it here so the folder listing does not rebuild.
        bottom: _selectMode && _selectedPaths.isNotEmpty
            ? Consumer(
                builder: (context, ref, _) => _buildSelectionBar(
                  ref.watch(extractProgressControllerProvider),
                  ref.watch(extractTransferSpeedProvider),
                ),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.consumerMode && !_selectMode)
              _buildConsumerHeader(context)
            else
              QuietHeader(
                title: widget.snapshotLabel,
                subtitle: _repository.name,
                compactTitle: true,
                onBack: _selectMode
                    ? _exitSelectMode
                    : _pathStack.length > 1
                    ? _onPop
                    : () => Navigator.of(context).maybePop(),
                actions: _selectMode
                    ? [
                        if (currentEntries != null)
                          QuietLink(
                            label: 'Select all',
                            onTap: () => _selectAll(currentEntries),
                          ),
                        QuietLink(label: 'Cancel', onTap: _exitSelectMode),
                      ]
                    : [
                        QuietLink(
                          label: 'Select',
                          onTap: hasSelectableFiles ? _enterSelectMode : null,
                        ),
                        IconButton(
                          tooltip: 'View, sort and filter',
                          onPressed: _showFilesMenu,
                          icon: const QuietIcon('ellipsis'),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
              ),
            if (!widget.consumerMode || _pathStack.length > 1) _buildPathRow(),
            if (widget.consumerMode) _buildSearchField(),
            Expanded(child: _buildCurrentDirectoryBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionBar(
    ExtractProgress extractProgress,
    double extractTransferSpeed,
  ) {
    final currentPath = _buildExtractProgressCurrentPath(extractProgress);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  label:
                      '${_selectedPaths.length} ${_selectedPaths.length == 1 ? 'file' : 'files'} selected',
                  child: ExcludeSemantics(
                    child: Text(
                      _selectedFileCountLabel,
                      style: context.quietBody.copyWith(
                        fontSize: 14,
                        color: context.quietInk,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 150,
                child: QuietPrimaryButton(
                  label: 'Download',
                  busy: _extractingSelection,
                  onPressed: _extractSelected,
                ),
              ),
            ],
          ),
          if (_extractingSelection) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: extractProgress.bytesTotal > 0
                  ? extractProgress.fraction
                  : null,
              minHeight: 4,
              borderRadius: BorderRadius.circular(2),
              semanticsLabel: 'Downloading selected files',
            ),
            const SizedBox(height: 8),
            QuietLink(label: 'Cancel', onTap: _cancelExtract),
            const SizedBox(height: 8),
            Text(
              _buildExtractProgressSummary(
                extractProgress,
                extractTransferSpeed,
              ),
              style: context.quietHint,
            ),
            if (currentPath != null) ...[
              const SizedBox(height: 4),
              Text(
                currentPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.codeTextStyle(context.quietHint),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

String _buildExtractProgressSummary(
  ExtractProgress progress,
  double transferSpeed,
) {
  final parts = <String>[];
  if (progress.bytesTotal > 0) {
    parts.add(
      '${TransferFormatters.formatPercent(progress.fraction)} complete',
    );
    parts.add(
      '${TransferFormatters.formatBytes(progress.bytesWritten)} / ${TransferFormatters.formatBytes(progress.bytesTotal)}',
    );
  } else if (progress.bytesWritten > 0) {
    parts.add(TransferFormatters.formatBytes(progress.bytesWritten));
  }
  if (progress.filesTotal > 0) {
    parts.add('${progress.filesFinished}/${progress.filesTotal} files');
  }
  if (transferSpeed > 0) {
    parts.add(TransferFormatters.formatRate(transferSpeed));
  }
  if (parts.isEmpty) {
    return 'Preparing download...';
  }
  return parts.join(' • ');
}

String? _buildExtractProgressCurrentPath(ExtractProgress progress) {
  final currentPath = progress.currentPath.trim();
  if (currentPath.isEmpty) {
    return null;
  }
  return 'Current: $currentPath';
}

class _TileSkeletonLines extends StatelessWidget {
  final bool compact;

  const _TileSkeletonLines({required this.compact});

  @override
  Widget build(BuildContext context) {
    final tone = context.quietHair;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: compact ? 52 : 72,
          height: 9,
          decoration: BoxDecoration(
            color: tone,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        SizedBox(height: compact ? 4 : 6),
        Container(
          width: compact ? 34 : 48,
          height: 7,
          decoration: BoxDecoration(
            color: tone,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ],
    );
  }
}

class _TileTrailingSkeleton extends StatelessWidget {
  const _TileTrailingSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: context.quietHair,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}

class _DirectoryListSkeleton extends StatelessWidget {
  final bool compact;

  const _DirectoryListSkeleton({required this.compact});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minHeight: compact ? 48 : 56),
      padding: EdgeInsets.symmetric(vertical: compact ? 9 : 13),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: Row(
        children: [
          const _TileTrailingSkeleton(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: compact ? 120 : 160,
                  height: 10,
                  decoration: BoxDecoration(
                    color: context.quietHair,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 6),
                const _TileSkeletonLines(compact: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DirectoryGridSkeleton extends StatelessWidget {
  const _DirectoryGridSkeleton();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _TileTrailingSkeleton(),
          const SizedBox(height: 12),
          Container(
            width: 96,
            height: 10,
            decoration: BoxDecoration(
              color: context.quietHair,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 8),
          const _TileSkeletonLines(compact: true),
        ],
      ),
    );
  }
}

class _PathSegment extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _PathSegment({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.quietBodySm.copyWith(
        fontSize: 13,
        fontWeight: onTap == null ? FontWeight.w600 : FontWeight.w500,
        color: onTap == null ? context.quietInk : context.quietMuted,
      ),
    );

    if (onTap == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        child: text,
      );
    }

    return Semantics(
      button: true,
      label: 'Open $label',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
            child: Center(child: text),
          ),
        ),
      ),
    );
  }
}

/// Shows the blocking "Extracting" dialog and returns a callback that
/// closes it. Calling the callback more than once is safe.
///
/// The dialog lives on the root navigator, so it is popped through that
/// navigator: inside the Backup tab's nested navigator,
/// `Navigator.of(context)` would pop the page behind the dialog instead.
@visibleForTesting
VoidCallback showExtractingDialog(
  BuildContext context,
  String fileName, {
  Future<void> Function()? onCancel,
}) {
  if (!context.mounted) return () {};
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    builder: (_) => _ExtractingDialog(fileName: fileName, onCancel: onCancel),
  ).then((_) => open = false);
  return () {
    if (!open) return;
    open = false;
    if (navigator.mounted) navigator.pop();
  };
}

class _ExtractingDialog extends ConsumerWidget {
  final String fileName;
  final Future<void> Function()? onCancel;
  const _ExtractingDialog({required this.fileName, this.onCancel});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(extractProgressControllerProvider);
    final transferSpeed = ref.watch(extractTransferSpeedProvider);
    final progressValue = progress.active && progress.bytesTotal > 0
        ? (progress.fraction >= 1 ? 0.99 : progress.fraction)
        : null;
    final currentPath = _buildExtractProgressCurrentPath(progress);

    return AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Downloading', style: context.quietTitle.copyWith(fontSize: 18)),
          const SizedBox(height: 8),
          Text(
            fileName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.quietBodySm,
          ),
          const SizedBox(height: 20),
          LinearProgressIndicator(
            value: progressValue,
            minHeight: 4,
            borderRadius: BorderRadius.circular(2),
            semanticsLabel: 'Downloading file',
          ),
          const SizedBox(height: 10),
          Text(
            _buildExtractProgressSummary(progress, transferSpeed),
            style: context.quietHint,
          ),
          if (currentPath != null) ...[
            const SizedBox(height: 4),
            Text(
              currentPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.codeTextStyle(context.quietHint),
            ),
          ],
        ],
      ),
      actions: [
        if (onCancel != null)
          TextButton(onPressed: onCancel, child: const Text('Cancel')),
      ],
    );
  }
}

class _FilesMenuSelection {
  const _FilesMenuSelection({
    required this.layout,
    required this.sort,
    required this.filter,
  });

  final FilesLayout layout;
  final SnapshotBrowserSortOption sort;
  final FileTypeFilter filter;
}
