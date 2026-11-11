import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/extract_progress.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../sharing/presentation/share_file_screen.dart';

enum SnapshotBrowserViewType { list, compact, grid }

enum SnapshotBrowserSortOption { nameAsc, nameDesc, sizeAsc, sizeDesc }

void _snapshotBrowserLog(String message) {
  if (!kDebugMode) return;
  debugPrint('[SnapshotBrowser] $message');
}

/// Browses the contents of a single restic snapshot stored in an rclone
/// backend.  The tree is navigated lazily — each directory is fetched on
/// demand via [FFIRepository.listDir].
class SnapshotBrowserScreen extends ConsumerStatefulWidget {
  final String snapshotID;
  final String password;
  final String snapshotLabel; // short human-readable id for the header
  final RepositoryConfig repository;

  const SnapshotBrowserScreen({
    super.key,
    required this.snapshotID,
    required this.password,
    required this.snapshotLabel,
    required this.repository,
  });

  @override
  ConsumerState<SnapshotBrowserScreen> createState() =>
      _SnapshotBrowserScreenState();
}

class _SnapshotBrowserScreenState extends ConsumerState<SnapshotBrowserScreen> {
  late final FFIRepository _ffiRepository;
  late final SelectedRepositorySessionFacade _repositorySessionFacade;
  late final RepositoryMetadataStore _dataStore;
  late RepositoryConfig _repository;
  bool _disposed = false;
  Future<void>? _connectFuture;
  String? _connectKey;
  bool _reconnectingAuth = false;
  bool _reconnectDialogVisible = false;

  final List<String> _pathStack = ['/'];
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

  SnapshotBrowserViewType _viewType = SnapshotBrowserViewType.list;
  SnapshotBrowserSortOption _sortOption = SnapshotBrowserSortOption.nameAsc;

  String get _currentPath => _pathStack.last;

  String get _selectedFileCountLabel =>
      '${_selectedPaths.length} file${_selectedPaths.length == 1 ? '' : 's'}';

  @override
  void initState() {
    super.initState();
    _ffiRepository = ref.read(ffiRepositoryProvider);
    _repositorySessionFacade = ref.read(
      selectedRepositorySessionFacadeProvider,
    );
    _dataStore = ref.read(repositoryMetadataStoreProvider);
    _repository = widget.repository;
    _loadDirectory('/');
    _warmupRepo();
  }

  @override
  void dispose() {
    _disposed = true;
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
      _invalidateSnapshotCache(oldWidget.snapshotID);
      _pathStack
        ..clear()
        ..add('/');
      _loadDirectory('/');
    }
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

    final nextStack = <String>['/'];
    if (normalizedPath != '/') {
      var current = '';
      for (final segment
          in normalizedPath.split('/').where((s) => s.isNotEmpty)) {
        current += '/$segment';
        nextStack.add(current);
      }
    }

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
    final dialogCompleter = Completer<void>();
    if (mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ExtractingDialog(fileName: name),
      ).then((_) {
        if (!dialogCompleter.isCompleted) dialogCompleter.complete();
      });
    }

    void dismissDialog() {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!dialogCompleter.isCompleted) dialogCompleter.complete();
    }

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
                  fallback: 'The file was extracted, but this device could not open it.',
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
              fallback: 'Could not extract that file. Check the connection and try again.',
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

  Future<void> _shareFile(
    String name,
    String fullPath,
    Map<String, dynamic> entry,
  ) async {
    if (kIsWeb) return;
    setState(() => _extracting.add(fullPath));
    ref.read(extractProgressControllerProvider.notifier).startPolling();
    final dialogCompleter = Completer<void>();
    if (mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ExtractingDialog(fileName: name),
      ).then((_) {
        if (!dialogCompleter.isCompleted) dialogCompleter.complete();
      });
    }
    void dismiss() {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!dialogCompleter.isCompleted) dialogCompleter.complete();
    }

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
            await _repositorySessionFacade.connectRepository(repository);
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
                icon: const Icon(Icons.link_rounded),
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
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: context.quietMuted,
                    ),
                    onPressed: () => Navigator.of(dialogContext).maybePop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: InteractiveViewer(
                child: buildExtractedImagePreview(localPath),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(Map<String, dynamic> entry) {
    final type = entry['type'] as String? ?? '';
    if (type == 'dir') return Icons.folder_rounded;
    final name = entry['name'] as String? ?? '';
    if (!name.contains('.')) return Icons.insert_drive_file_rounded;
    final ext = name.split('.').last.toLowerCase();
    if (_isImage(ext)) return Icons.image_rounded;
    if (const {'mp4', 'mov', 'mkv', 'avi', 'webm'}.contains(ext)) {
      return Icons.video_file_rounded;
    }
    if (const {'mp3', 'wav', 'flac', 'ogg', 'aac'}.contains(ext)) {
      return Icons.audio_file_rounded;
    }
    if (const {'pdf'}.contains(ext)) return Icons.picture_as_pdf_rounded;
    if (const {'zip', 'tar', 'gz', 'bz2', 'xz', '7z', 'rar'}.contains(ext)) {
      return Icons.folder_zip_rounded;
    }
    if (const {
      'txt',
      'md',
      'log',
      'csv',
      'json',
      'yaml',
      'yml',
      'xml',
      'toml',
      'ini',
      'conf',
    }.contains(ext)) {
      return Icons.description_rounded;
    }
    return Icons.insert_drive_file_rounded;
  }

  String _fmtSize(dynamic raw) {
    final bytes = (raw as num?)?.toInt() ?? 0;
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)}GB';
  }

  String? _fmtEntryDate(Map<String, dynamic> entry) {
    final raw = entry['mtime'];
    if (raw is! String || raw.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed == null) return null;
    return '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-'
        '${parsed.day.toString().padLeft(2, '0')}';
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

  List<Map<String, dynamic>> _sortedEntries(
    List<Map<String, dynamic>> entries,
  ) {
    final sorted = List<Map<String, dynamic>>.from(entries);
    sorted.sort((a, b) {
      final aDir = (a['type'] as String? ?? '') == 'dir';
      final bDir = (b['type'] as String? ?? '') == 'dir';
      if (aDir != bDir) return aDir ? -1 : 1;

      final an = (a['name'] as String? ?? '').toLowerCase();
      final bn = (b['name'] as String? ?? '').toLowerCase();
      final sizeCompare = _entrySize(a).compareTo(_entrySize(b));

      switch (_sortOption) {
        case SnapshotBrowserSortOption.nameAsc:
          return an.compareTo(bn);
        case SnapshotBrowserSortOption.nameDesc:
          return bn.compareTo(an);
        case SnapshotBrowserSortOption.sizeAsc:
          return sizeCompare != 0 ? sizeCompare : an.compareTo(bn);
        case SnapshotBrowserSortOption.sizeDesc:
          return sizeCompare != 0 ? -sizeCompare : an.compareTo(bn);
      }
    });
    return sorted;
  }

  String _sortLabel(SnapshotBrowserSortOption option) {
    switch (option) {
      case SnapshotBrowserSortOption.nameAsc:
        return 'Name A-Z';
      case SnapshotBrowserSortOption.nameDesc:
        return 'Name Z-A';
      case SnapshotBrowserSortOption.sizeAsc:
        return 'Size small-large';
      case SnapshotBrowserSortOption.sizeDesc:
        return 'Size large-small';
    }
  }

  Widget _buildViewSwitcher() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final type in SnapshotBrowserViewType.values)
          _ViewToggleButton(
            label: _viewLabel(type),
            icon: switch (type) {
              SnapshotBrowserViewType.list => Icons.view_agenda_rounded,
              SnapshotBrowserViewType.compact => Icons.reorder_rounded,
              SnapshotBrowserViewType.grid => Icons.grid_view_rounded,
            },
            selected: _viewType == type,
            onTap: () => setState(() => _viewType = type),
          ),
      ],
    );
  }

  String _viewLabel(SnapshotBrowserViewType type) {
    return switch (type) {
      SnapshotBrowserViewType.list => 'List view',
      SnapshotBrowserViewType.compact => 'Compact view',
      SnapshotBrowserViewType.grid => 'Grid view',
    };
  }

  Widget _buildPathRow() {
    final segments = _currentPath == '/'
        ? const <String>[]
        : _currentPath
              .split('/')
              .where((segment) => segment.isNotEmpty)
              .toList();
    final compact = MediaQuery.sizeOf(context).width < 600;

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
                    label: '/',
                    onTap: _pathStack.length > 1
                        ? () => _jumpToPath('/')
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
                              '/${segments.take(index + 1).join('/')}',
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          PopupMenuButton<SnapshotBrowserSortOption>(
            tooltip: 'Sort',
            onSelected: (value) => setState(() => _sortOption = value),
            itemBuilder: (context) => SnapshotBrowserSortOption.values
                .map(
                  (option) => PopupMenuItem(
                    value: option,
                    child: Row(
                      children: [
                        Icon(
                          option == _sortOption
                              ? Icons.check_rounded
                              : Icons.swap_vert_rounded,
                          size: 16,
                          color: option == _sortOption
                              ? context.quietInk
                              : context.quietFaint,
                        ),
                        const SizedBox(width: 10),
                        Text(_sortLabel(option), style: context.quietBodySm),
                      ],
                    ),
                  ),
                )
                .toList(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(
                height: 48,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.swap_vert_rounded,
                      size: 16,
                      color: context.quietMuted,
                    ),
                    if (!compact) ...[
                      const SizedBox(width: 6),
                      Text(_sortLabel(_sortOption), style: context.quietLabel),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (!compact) ...[const SizedBox(width: 8), _buildViewSwitcher()],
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
    final icon = _iconFor(entry);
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
                  width: 32,
                  child: Center(
                    child: isFolderLoading
                        ? const _TileTrailingSkeleton()
                        : Icon(
                            isExtracting ? Icons.more_horiz_rounded : icon,
                            size: 18,
                            color: type == 'dir'
                                ? context.quietMuted
                                : context.quietFaint,
                          ),
                  ),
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
              const SizedBox(width: 12),
              if (type == 'dir')
                isFolderLoading
                    ? const _TileTrailingSkeleton()
                    : QuietGlyph(
                        'chevron-right',
                        size: 15,
                        color: context.quietFaint,
                      )
              else if (!_selectMode)
                PopupMenuButton<String>(
                  tooltip: 'File actions',
                  onSelected: (action) {
                    if (action == 'share') {
                      _shareFile(name, fullPath, entry);
                    } else {
                      _openFile(name, fullPath, entry);
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'open', child: Text('Open')),
                    if (!kIsWeb)
                      const PopupMenuItem(value: 'share', child: Text('Share')),
                  ],
                ),
            ],
          ),
        ),
      ),
    );

    return MergeSemantics(
      child: Semantics(checked: isFile ? isSelected : null, child: tile),
    );
  }

  Widget _buildGridTile(Map<String, dynamic> entry) {
    final name = entry['name'] as String? ?? '';
    final type = entry['type'] as String? ?? 'file';
    final fullPath = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    final icon = _iconFor(entry);
    final isExtracting = _extracting.contains(fullPath);
    final isFolderLoading = type == 'dir' && _isFolderLoading(fullPath);
    final isSelected = _selectMode && _selectedPaths.contains(fullPath);
    final isFile = type != 'dir';

    final tile = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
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
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (isFolderLoading)
                    const _TileTrailingSkeleton()
                  else
                    Icon(
                      isExtracting ? Icons.more_horiz_rounded : icon,
                      size: 18,
                      color: type == 'dir'
                          ? context.quietMuted
                          : context.quietFaint,
                    ),
                  const Spacer(),
                  if (_selectMode && isFile)
                    Checkbox(
                      value: isSelected,
                      onChanged: isExtracting
                          ? null
                          : (_) => _toggleSelect(fullPath),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.quietTitleSm.copyWith(fontSize: 14),
              ),
              const SizedBox(height: 5),
              if (isFolderLoading)
                const _TileSkeletonLines(compact: true)
              else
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
    );

    return MergeSemantics(
      child: Semantics(checked: isFile ? isSelected : null, child: tile),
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
                            : const Icon(Icons.link_rounded, size: 18),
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

    final sorted = _sortedEntries(entries);

    switch (_viewType) {
      case SnapshotBrowserViewType.list:
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: sorted.length,
          itemBuilder: (context, index) => _buildListTile(
            sorted[index],
            compact: false,
            isLast: index == sorted.length - 1,
          ),
        );
      case SnapshotBrowserViewType.compact:
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: sorted.length,
          itemBuilder: (context, index) => _buildListTile(
            sorted[index],
            compact: true,
            isLast: index == sorted.length - 1,
          ),
        );
      case SnapshotBrowserViewType.grid:
        return GridView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            crossAxisSpacing: 16,
            mainAxisSpacing: 8,
            mainAxisExtent: _gridTileExtent(context),
          ),
          itemCount: sorted.length,
          itemBuilder: (context, index) => _buildGridTile(sorted[index]),
        );
    }
  }

  /// Grid tiles grow with the user's text size instead of clipping content at
  /// a fixed aspect ratio.
  double _gridTileExtent(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return (132 + (textScale - 1) * 64).clamp(132.0, 360.0);
  }

  Widget _buildDirectorySkeleton() {
    switch (_viewType) {
      case SnapshotBrowserViewType.list:
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: 8,
          itemBuilder: (_, _) => const _DirectoryListSkeleton(compact: false),
        );
      case SnapshotBrowserViewType.compact:
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: 10,
          itemBuilder: (_, _) => const _DirectoryListSkeleton(compact: true),
        );
      case SnapshotBrowserViewType.grid:
        return GridView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            crossAxisSpacing: 16,
            mainAxisSpacing: 8,
            mainAxisExtent: _gridTileExtent(context),
          ),
          itemCount: 10,
          itemBuilder: (_, _) => const _DirectoryGridSkeleton(),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final extractProgress = ref.watch(extractProgressControllerProvider);
    final extractTransferSpeed = ref.watch(extractTransferSpeedProvider);
    final compactHeader = MediaQuery.sizeOf(context).width < 600;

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
        maxWidth: 1040,
        vertical: 40,
        scrollable: false,
        bottom: _selectMode && _selectedPaths.isNotEmpty
            ? _buildSelectionBar(extractProgress, extractTransferSpeed)
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QuietHeader(
              title: 'Version ${widget.snapshotLabel}',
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
                      if (compactHeader)
                        PopupMenuButton<SnapshotBrowserViewType>(
                          tooltip: 'Change file view',
                          initialValue: _viewType,
                          icon: Icon(
                            Icons.view_agenda_rounded,
                            size: 18,
                            color: context.quietMuted,
                          ),
                          onSelected: (value) =>
                              setState(() => _viewType = value),
                          itemBuilder: (context) => [
                            for (final type in SnapshotBrowserViewType.values)
                              PopupMenuItem(
                                value: type,
                                child: Text(
                                  _viewLabel(type),
                                  style: context.quietBodySm,
                                ),
                              ),
                          ],
                        ),
                    ],
            ),
            _buildPathRow(),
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

class _ViewToggleButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ViewToggleButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              icon,
              size: 18,
              color: selected ? context.quietInk : context.quietFaint,
            ),
          ),
        ),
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
      style: context.codeTextStyle(
        context.quietBodySm.copyWith(fontSize: 12.5),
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

class _ExtractingDialog extends ConsumerWidget {
  final String fileName;
  const _ExtractingDialog({required this.fileName});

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
          Text('Extracting', style: context.quietTitle.copyWith(fontSize: 18)),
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
            semanticsLabel: 'Extracting file',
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
    );
  }
}
