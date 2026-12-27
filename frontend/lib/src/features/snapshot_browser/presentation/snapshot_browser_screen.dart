import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/utils/time_formatters.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/ffi/transfer_journal.dart';
import '../../../core/platform/bounded_image.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/platform/folder_archive.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform/selection_download.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_button_pair.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_choice_chip.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_folder_tabs.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_segmented.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tap_target.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/presentation/restore_approval_screens.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../activity/application/inline_jobs.dart';
import '../../activity/application/job_results.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/extract_progress.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../files/application/backup_places.dart'
    show backupVersionsServiceProvider;
import '../../files/application/files_providers.dart';
import '../../files/domain/backup_versions.dart' show snapshotRootId;
import '../../files/domain/file_view.dart'
    show FilesLayout, FilesTypeFilter, extensionMatches, photoExtensions;
import '../../files/domain/location_models.dart'
    show FileEntry, LocationsException;
import '../../files/domain/typed_path.dart' show childLocationId;
import '../../files/presentation/backup_version_flows.dart'
    show showRestoreVersionDialog;
import '../../files/presentation/files_errors.dart' show showFilesError;
import '../../restore/domain/incomplete_restore.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../sharing/presentation/share_file_screen.dart';
import 'thumbnail_loader.dart';
import 'tone_controls.dart';

enum SnapshotBrowserSortOption {
  nameAsc,
  nameDesc,
  newest,
  oldest,
  sizeAsc,
  sizeDesc,
}

void _snapshotBrowserLog(String message) {
  if (!kDebugMode) return;
  debugPrint('[SnapshotBrowser] $message');
}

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

  /// Whether the browser runs on the web build (sharing shows the
  /// warning toast). Tests override this to cover the web branch on the VM.
  final bool isWeb;

  const SnapshotBrowserScreen({
    super.key,
    required this.snapshotID,
    required this.snapshotLabel,
    required this.repository,
    this.consumerMode = false,
    this.headerSubtitle,
    this.onChangeVersion,
    this.changeVersionLabel = 'Change version',
    this.isWeb = kIsWeb,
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
  bool _reconnectBannerVisible = false;
  bool _errorDetailsOpen = false;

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
  int _activeSelectionCount = 0;

  FilesLayout _layout = FilesLayout.list;
  SnapshotBrowserSortOption _sortOption = SnapshotBrowserSortOption.nameAsc;
  FilesTypeFilter _typeFilter = FilesTypeFilter.all;
  // A thumbnail downloads and decodes the whole original image, so only
  // images up to _maxThumbnailBytes get one, a few downloads at a time.
  static const _maxThumbnailBytes = 8 * 1024 * 1024;
  static const _maxThumbnailLoads = 3;
  static const _maxThumbnailsKept = 120;
  final Map<String, Future<Uint8List?>> _thumbFutures = {};
  int _thumbnailLoads = 0;
  final Queue<Completer<void>> _thumbnailWaiters = Queue();
  Map<String, dynamic>? _selectedEntry;
  Map<String, dynamic>? _selectedChildEntry;
  bool _detailsPaneOpen = true;
  String? _columnsPrefetchPath;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  String get _currentPath => _pathStack.last;

  @override
  void initState() {
    super.initState();
    if (widget.consumerMode) {
      _layout = FilesLayout.list;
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
              .prepareRepository(widget.repository.id)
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
    unawaited(
      _loadDirectory(path).catchError((_) => const <Map<String, dynamic>>[]),
    );
  }

  String _cacheKey(String path, {String? snapshotID}) {
    return '${snapshotID ?? widget.snapshotID}|${_normalizePath(path)}';
  }

  String _normalizePath(String path) {
    final segments = path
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
          widget.repository.id,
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
        unawaited(_metadataRefreshLoads.remove(key));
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
                widget.repository.id,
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
            .catchError((Object error) {
              _loadErrors[key] = error;
              _loadingPaths.remove(key);
              _snapshotBrowserLog(
                'loadDirectory failed path=$normalizedPath elapsed=${stopwatch.elapsedMilliseconds}ms error=$error',
              );
              if (mounted) {
                setState(() {});
                unawaited(_showReconnectBannerIfNeeded(error));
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
      setState(() {
        _pathStack.add(next);
        _selectedEntry = null;
        _selectedChildEntry = null;
        _detailsPaneOpen = true;
      });
    }

    _loadDirectory(next).catchError((Object error) {
      if (!mounted) {
        return const <Map<String, dynamic>>[];
      }
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: 'Could not open that folder. Try again.',
        ),
        type: ToneToastType.error,
        actionLabel: 'Retry',
        onAction: () => _retryDirectoryLoad(next),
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
        _selectedEntry = null;
        _selectedChildEntry = null;
        _detailsPaneOpen = true;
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
      setState(() {
        _pathStack.removeLast();
        _selectedEntry = null;
        _selectedChildEntry = null;
        _detailsPaneOpen = true;
      });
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
    if (_disposed || _extracting.contains(fullPath)) return;
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    // The engine stops all of them at once, so only one runs.
    if (progressController.isBusy) {
      _downloadNotStarted(uiErrorMessage(transferBusy));
      return;
    }
    final progressWatch = ref.listenManual(
      extractProgressControllerProvider,
      (_, _) {},
    );
    setState(() {
      _selectedEntry = entry;
      _detailsPaneOpen = true;
      _extracting.add(fullPath);
    });
    progressController.startPolling();

    try {
      final localPath = await _extractOne(fullPath, entry);
      if (localPath == null || !mounted) return;
      progressController.stopPolling();
      setState(() => _extracting.remove(fullPath));

      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
      if (_isImage(ext)) {
        await _showImagePreview(
          localPath,
          name,
          fullPath,
          _entrySubtitle(entry, withYear: true),
        );
      } else {
        // Another app gets the file here. Asked only now, so an approval is
        // not spent on a file that cannot be read.
        if (!await _copyOutApproved([fullPath]) || !mounted) return;
        final errorMessage = await openExtractedFile(localPath);
        if (errorMessage != null && mounted) {
          showToneToast(
            context,
            message: uiErrorMessage(
              Exception(errorMessage),
              fallback:
                  'The file was downloaded, but this device could not open it.',
            ),
            type: ToneToastType.error,
            actionLabel: 'Retry',
            onAction: () {
              if (mounted) {
                _openFile(name, fullPath, entry);
              }
            },
          );
        }
      }
    } on Object catch (error) {
      if (!mounted) return;
      if (_isCancelledTransfer(error)) {
        showToneToast(
          context,
          message: 'Download cancelled',
          type: ToneToastType.info,
        );
        return;
      }
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: 'Could not download that file. Check the connection and try again.',
        ),
        type: ToneToastType.error,
        actionLabel: 'Retry',
        onAction: () {
          if (mounted) {
            _openFile(name, fullPath, entry);
          }
        },
      );
    } finally {
      progressWatch.close();
      progressController.stopPolling();
      if (mounted) {
        setState(() => _extracting.remove(fullPath));
      }
    }
  }

  /// Reads one file out of the version and returns where its copy is on this
  /// device, or null when the screen was closed meanwhile.
  Future<String?> _extractOne(
    String fullPath,
    Map<String, dynamic> entry,
  ) async {
    await _ensureConnected();
    if (_disposed) return null;
    // The entry can be in another folder than the one on screen: the columns
    // and the details pane show several.
    final parentTreeId = await _resolveParentTreeIdForEntry(
      _parentPath(fullPath),
      entry,
    );
    if (_disposed) return null;
    return _ffiRepository.extractFileWithProgress(
      snapshotId: widget.snapshotID,
      filePath: fullPath,
      backupId: widget.repository.id,
      parentTreeId: parentTreeId,
    );
  }

  String _parentPath(String fullPath) {
    final slash = fullPath.lastIndexOf('/');
    return slash <= 0 ? '/' : fullPath.substring(0, slash);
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
      'heif',
      'svg',
    }.contains(ext);
  }

  /// Stops the running download; its call then fails as cancelled.
  Future<void> _cancelExtract() =>
      _ffiRepository.cancelOperation(EngineOperation.extract);

  Future<void> _cancelSelectionExtract() async {
    try {
      await ref.read(extractProgressControllerProvider.notifier).cancel();
    } on Object catch (error) {
      debugPrint('[SnapshotBrowser] cancel download failed: $error');
    }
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
            final session = await _repositorySessionFacade.connectRepository(
              repository,
            );
            if (!_disposed) _ffiRepository = session.ffiRepository;
            _snapshotBrowserLog(
              'ensureConnected done remote=$normalizedRemote path=$normalizedPath elapsed=${stopwatch.elapsedMilliseconds}ms',
            );
          } on Object catch (error) {
            unawaited(_showReconnectBannerIfNeeded(error));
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

  static const _reconnectBody =
      'Cloud access for this backup has expired. Reconnect the account to keep browsing this version without leaving the current screen.';

  Future<void> _showReconnectBannerIfNeeded(Object error) async {
    final reconnectLabel = _reconnectLabel();
    if (!mounted ||
        _disposed ||
        _reconnectingAuth ||
        reconnectLabel == null ||
        error is! FfiException ||
        !error.isRemoteAuthExpired) {
      return;
    }
    if (!_reconnectBannerVisible) {
      setState(() => _reconnectBannerVisible = true);
    }
  }

  Future<void> _openReconnectSheet() async {
    final reconnectLabel = _reconnectLabel();
    if (!mounted ||
        _disposed ||
        _reconnectDialogVisible ||
        _reconnectingAuth ||
        reconnectLabel == null) {
      return;
    }
    _reconnectDialogVisible = true;
    try {
      await showToneSheet<void>(
        context,
        title: 'Reconnect Cloud Account',
        subtitle: _reconnectBody,
        builder: (sheetContext) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ToneButton(
                label: reconnectLabel,
                icon: 'link',
                expand: true,
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_startReconnectFlow());
                },
              ),
              const SizedBox(height: 8),
              ToneButton(
                label: 'Not now',
                kind: ToneButtonKind.quiet,
                expand: true,
                onPressed: () => Navigator.of(sheetContext).pop(),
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
              builder: (_) => SetupScreen(reconnectRepository: _repository),
            ),
          );
      if (!mounted || updatedRepository == null) {
        return;
      }

      setState(() {
        _repository = updatedRepository;
        _reconnectBannerVisible = false;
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

  Widget _buildCurrentDirectoryBody({required bool threeColumns}) {
    final currentKey = _cacheKey(_currentPath);
    final loadedEntries = _getLoadedEntries(currentKey);
    if (loadedEntries != null) {
      return _buildDirectoryContent(loadedEntries, threeColumns: threeColumns);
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

  /// The files of a folder that pass the search and the type filter.
  List<Map<String, dynamic>> _visibleEntries(
    List<Map<String, dynamic>> entries,
  ) => _searchMatches(_sortedEntries(entries)).where(_matchesFilter).toList();

  List<Map<String, dynamic>> _searchMatches(
    List<Map<String, dynamic>> entries,
  ) => _searchQuery.isEmpty
      ? entries
      : entries
            .where(
              (entry) => (entry['name'] as String? ?? '')
                  .toLowerCase()
                  .contains(_searchQuery),
            )
            .toList();

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      // A running download keeps its selection so the job pill can show its
      // file count and return to the selection bar.
      if (!_extractingSelection) _selectedPaths.clear();
    });
  }

  /// Selects the files the person can see: a search or type filter leaves the
  /// others out.
  void _selectAll(List<Map<String, dynamic>> entries) {
    setState(() {
      for (final e in _visibleEntries(entries)) {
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

  /// Asks for approval first when this backup is in a workspace whose policy
  /// needs it. A denied or failed request stops the copy.
  Future<bool> _copyOutApproved(List<String> paths) async {
    try {
      return await requireCopyOutApproval(
        context,
        ref,
        backupId: widget.repository.id,
        backupName: widget.repository.name,
        paths: paths,
      );
    } on Object catch (error) {
      debugPrint('[SnapshotBrowser] approval check failed: $error');
      if (mounted) {
        showToneToast(
          context,
          message: approvalErrorText(error),
          type: ToneToastType.error,
        );
      }
      return false;
    }
  }

  /// The most a phone saves at once: the save dialog takes the whole file
  /// from memory.
  static const _maxPhoneDownloadBytes = 200 << 20;

  bool get _savesWithDialog =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  int _sizeOf(List<String> paths) {
    final wanted = paths.toSet();
    var total = 0;
    for (final folder in {...paths.map(_parentPath)}) {
      for (final entry
          in _loadedEntriesByPath[_cacheKey(folder)] ??
              const <Map<String, dynamic>>[]) {
        if (wanted.contains(
          _joinPath(folder, entry['name'] as String? ?? ''),
        )) {
          total += _entrySize(entry);
        }
      }
    }
    return total;
  }

  void _downloadNotStarted(String message) {
    if (!mounted) return;
    showToneToast(context, message: message, type: ToneToastType.warning);
  }

  /// Downloads [retryPaths], or the selection. A computer asks for the folder
  /// first; a retry goes to the [folder] the person already picked, under the
  /// approval it already has.
  Future<void> _extractSelected({
    List<String>? retryPaths,
    String? folder,
  }) async {
    if (_extractingSelection) return;
    final paths = List<String>.unmodifiable(
      retryPaths ?? _selectedPaths.toList(),
    );
    if (paths.isEmpty) return;
    final repository = _repository;
    final extractSupport = RepositoryCapabilities.operationsFor(repository)
        .multiExtract;
    if (!extractSupport.isAvailable) {
      _downloadNotStarted(
        extractSupport.unavailableReason ??
            RepositoryCapabilities.unsupportedMutationReason,
      );
      return;
    }
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    if (progressController.isBusy) {
      _downloadNotStarted(uiErrorMessage(transferBusy));
      return;
    }
    if (!widget.isWeb &&
        _savesWithDialog &&
        _sizeOf(paths) > _maxPhoneDownloadBytes) {
      _downloadNotStarted(
        'Too large to save at once. Choose fewer files, or recover this '
        'version to a folder.',
      );
      return;
    }
    setState(() {
      _extractingSelection = true;
      _activeSelectionCount = paths.length;
    });
    try {
      var destPath = '';
      if (!widget.isWeb && !_savesWithDialog) {
        folder ??= await ref.read(downloadFolderPickerProvider)();
        if (folder == null || folder.trim().isEmpty || !mounted) return;
        destPath = newDownloadFolder(folder);
      }
      if (retryPaths == null) {
        // The approval is good for one download, so it comes last.
        try {
          await _ensureConnected();
        } on Object catch (error) {
          _downloadNotStarted(uiErrorMessage(error, fallback: _downloadFailed));
          return;
        }
        if (!mounted || !await _copyOutApproved(paths) || !mounted) return;
      }
      await _runSelectionDownload(repository, paths, destPath, folder);
    } finally {
      if (mounted) {
        setState(() {
          _extractingSelection = false;
          _activeSelectionCount = 0;
        });
      }
    }
  }

  static const _downloadFailed =
      'Could not prepare the download. Check the connection and try again.';

  Future<void> _runSelectionDownload(
    RepositoryConfig repository,
    List<String> paths,
    String destPath,
    String? folder,
  ) async {
    final snapshotId = widget.snapshotID;
    final backupId = widget.repository.id;
    final progressWatch = ref.listenManual(
      extractProgressControllerProvider,
      (_, _) {},
    );
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    // Reports the outcome when the user left this screen while it ran.
    final jobResults = ref.read(jobResultsProvider.notifier);
    final deliverResult = ref.read(extractResultDelivererProvider);
    try {
      await _ensureConnected();
      if (_disposed) return;
      // Start polling progress
      progressController.startPolling();
      final result = await _ffiRepository.extractSelection(
        snapshotId: snapshotId,
        paths: paths,
        backupId: backupId,
        destPath: destPath.isEmpty ? null : destPath,
      );
      final openError = await deliverResult(result);
      final outcome = openError == null
          ? downloadOutcome(paths.length, result, destPath: destPath)
          : (message: openError, sub: null, type: ToneToastType.error);
      if (!mounted) {
        await jobResults.report(
          message: outcome.message,
          sub: outcome.sub,
          type: outcome.type,
        );
        return;
      }
      showToneToast(
        context,
        message: outcome.message,
        sub: outcome.sub,
        type: outcome.type,
      );
      if (openError == null) {
        setState(() {
          _selectMode = false;
          _selectedPaths.clear();
        });
      }
    } on Object catch (e) {
      // Pause and Cancel both stop the engine as cancelled; the paused state
      // takes over the selection bar. A real Cancel still reports its toast.
      if (_isCancelledTransfer(e)) {
        if (progressController.wasCancelRequested) {
          await discardDownloadFolder(destPath);
          if (mounted) {
            showToneToast(
              context,
              message: 'Download cancelled',
              type: ToneToastType.info,
            );
          } else {
            await jobResults.report(
              message: 'Download cancelled',
              type: ToneToastType.info,
            );
          }
        }
        return;
      }
      final message = uiErrorMessage(e, fallback: _downloadFailed);
      if (!mounted) {
        final retryEntry = TransferRequest(
          id: 'extract-retry-${DateTime.now().microsecondsSinceEpoch}',
          kind: TransferKinds.extractSelection,
          repositoryId: repository.id,
          remote: SelectedRepositorySessionFacade.effectiveRemoteForRepository(
            repository,
          ),
          path: repository.path,
          snapshotId: snapshotId,
          destPath: destPath,
          paths: paths,
          createdAtMillis: DateTime.now().millisecondsSinceEpoch,
        );
        await discardDownloadFolder(destPath);
        await jobResults.report(
          message: message,
          type: ToneToastType.error,
          actionLabel: 'Retry',
          onAction: () {
            progressController
                .retryTransfer(retryEntry, keepPaused: false)
                .ignore();
          },
        );
        return;
      }
      await discardDownloadFolder(destPath);
      if (!mounted) return;
      showToneToast(
        context,
        message: message,
        type: ToneToastType.error,
        actionLabel: 'Retry',
        onAction: () {
          if (mounted) {
            _extractSelected(retryPaths: paths, folder: folder);
          }
        },
      );
    } finally {
      progressWatch.close();
      progressController.stopPolling();
    }
  }

  bool _isCancelledTransfer(Object error) =>
      (error is FfiException && error.isCancelled) || isCancelledError(error);

  String _selectionCountLabel(int count) =>
      '$count file${count == 1 ? '' : 's'}';

  Future<void> _resumeExtract() async {
    if (_extractingSelection) return;
    final paused = ref.read(extractPausedProvider);
    final count = paused?.paths.length ?? _selectedPaths.length;
    if (count <= 0) return;
    setState(() {
      _extractingSelection = true;
      _activeSelectionCount = count;
    });
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    try {
      // The controller finishes the resumed download and reports its outcome
      // through jobResultsProvider, so it reaches the user even after this
      // screen is gone.
      final result = await progressController.resume();
      if (!mounted) return;
      if (result != null) {
        setState(() {
          _selectMode = false;
          _selectedPaths.clear();
        });
      }
    } on Object catch (error) {
      if (!mounted) return;
      // Paused or cancelled resumes stop silently; real failures are already
      // reported by the controller.
      if (_isCancelledTransfer(error)) return;
    } finally {
      if (mounted) {
        setState(() {
          _extractingSelection = false;
          _activeSelectionCount = 0;
        });
      }
    }
  }

  Future<void> _cancelPausedExtract() async {
    try {
      await ref.read(extractProgressControllerProvider.notifier).cancel();
    } on Object catch (error) {
      debugPrint('[SnapshotBrowser] cancel paused download failed: $error');
    }
    if (!mounted) return;
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
      _activeSelectionCount = 0;
      _extractingSelection = false;
    });
    showToneToast(
      context,
      message: 'Download cancelled',
      type: ToneToastType.info,
    );
  }

  Future<void> _showImagePreview(
    String localPath,
    String name,
    String fullPath,
    String subtitle,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (viewerContext) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              Navigator.of(viewerContext).maybePop();
            },
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Close',
                            icon: const QuietGlyph(
                              'x',
                              size: 20,
                              color: Colors.white,
                            ),
                            onPressed: () => Navigator.of(viewerContext).pop(),
                          ),
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13,
                                height: 18 / 13,
                                color: Color(0xFFE8E8E8),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Share',
                            icon: const QuietGlyph(
                              'share-2',
                              size: 20,
                              color: Colors.white,
                            ),
                            onPressed: () {
                              Navigator.of(viewerContext).pop();
                              unawaited(_openShare(localPath, name, fullPath));
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: 900,
                              maxHeight: 720,
                            ),
                            child: SizedBox.expand(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: ColoredBox(
                                  color: const Color(0xFF0D0D0D),
                                  child: InteractiveViewer(
                                    maxScale: 5,
                                    child: buildExtractedImagePreview(
                                      localPath,
                                      // Enough pixels for the screen and some zoom.
                                      maxDimension:
                                          (MediaQuery.sizeOf(viewerContext)
                                                      .longestSide *
                                                  MediaQuery.devicePixelRatioOf(
                                                    viewerContext,
                                                  ) *
                                                  1.5)
                                              .round(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        subtitle,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 12,
                          height: 16 / 12,
                          color: Color(0xFF8A8A8A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the share screen for a copy on this device. Sharing takes the item
  /// out of the backup, so it asks like a copy out.
  Future<void> _openShare(
    String localPath,
    String name,
    String fullPath,
  ) async {
    if (widget.isWeb) {
      _sharingNeedsApp();
      return;
    }
    if (!await _copyOutApproved([fullPath]) || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            ShareFileScreen(initialName: name, initialPath: localPath),
      ),
    );
  }

  void _sharingNeedsApp() {
    showToneToast(
      context,
      message: 'Sharing works in the desktop and mobile apps.',
      type: ToneToastType.warning,
      icon: 'share-2',
    );
  }

  String? _fmtEntryDate(Map<String, dynamic> entry, {bool withYear = false}) {
    final raw = entry['mtime'];
    if (raw is! String || raw.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed == null) return null;
    // Short month and day ("Dec 11") for rows; add the year.
    final day = '${monthNames[parsed.month - 1]} ${parsed.day}';
    return withYear ? '$day, ${parsed.year}' : day;
  }

  String _entrySubtitle(Map<String, dynamic> entry, {bool withYear = false}) {
    final type = entry['type'] as String? ?? 'file';
    final date = _fmtEntryDate(entry, withYear: withYear);
    if (type == 'dir') {
      return date == null ? 'Folder' : 'Folder · $date';
    }
    final size = TransferFormatters.formatBytes(_entrySize(entry));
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

  // The same for _siblingFolders, which sorts the folder above.
  List<Map<String, dynamic>>? _siblingMemoInput;
  SnapshotBrowserSortOption? _siblingMemoOption;
  List<String> _siblingMemoNames = const [];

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
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    return Padding(
      padding: EdgeInsets.only(top: wide ? 0 : 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: widget.onChangeVersion != null ? 2 : 1,
                child: Text(
                  'Files',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.toneTabTitle,
                ),
              ),
              if (widget.onChangeVersion != null)
                Flexible(
                  flex: 3,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Transform.translate(
                      offset: Offset(0, wide ? 6 : 5),
                      child: ToneLink(
                        label: widget.changeVersionLabel,
                        color: ToneRole.device.accent(brightness),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 0,
                          vertical: 6,
                        ),
                        onTap: widget.onChangeVersion,
                      ),
                    ),
                  ),
                ),
              SizedBox(width: wide ? 18 : 8),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Transform.translate(
                  offset: Offset(wide ? 4 : 0, 0),
                  child: ToneTapTarget(
                    minSize: 44,
                    layoutWidth: 22,
                    layoutHeight: 22,
                    child: Semantics(
                      button: true,
                      label: 'View, sort and filter',
                      onTap: _showFilesMenu,
                      excludeSemantics: true,
                      child: Tooltip(
                        message: 'View, sort and filter',
                        excludeFromSemantics: true,
                        child: InkWell(
                          onTap: _showFilesMenu,
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: QuietIcon(
                              'ellipsis',
                              size: 22,
                              color: mono.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (widget.headerSubtitle != null) ...[
            SizedBox(height: wide ? 10 : 8),
            Text(
              widget.headerSubtitle!,
              style: context.toneBody.copyWith(fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showFilesMenu() async {
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    var layout = _layout;
    var sort = _sortOption;
    var filter = _typeFilter;
    final result = await showToneSheet<_FilesMenuSelection>(
      context,
      title: 'View & sort',
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, sheetSetState) {
            final mono = context.mono;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('VIEW', style: context.toneSectionLabel),
                SizedBox(height: wide ? 6 : 4),
                ToneSegmented<FilesLayout>(
                  options: const [
                    ToneSelectOption(
                      value: FilesLayout.mosaic,
                      label: 'Mosaic',
                    ),
                    ToneSelectOption(value: FilesLayout.list, label: 'List'),
                    ToneSelectOption(
                      value: FilesLayout.gallery,
                      label: 'Gallery',
                    ),
                    ToneSelectOption(
                      value: FilesLayout.columns,
                      label: 'Columns',
                    ),
                  ],
                  selected: layout,
                  onSelected: (value) => sheetSetState(() => layout = value),
                ),
                SizedBox(height: wide ? 20 : 14),
                Text('SORT', style: context.toneSectionLabel),
                SizedBox(height: wide ? 6 : 4),
                for (final value in SnapshotBrowserSortOption.values)
                  InkWell(
                    onTap: () => sheetSetState(() => sort = value),
                    borderRadius: BorderRadius.circular(8),
                    child: Semantics(
                      button: true,
                      selected: sort == value,
                      child: SizedBox(
                        height: 30,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _sortLabel(value),
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 14,
                                  height: 20 / 14,
                                  fontWeight: sort == value
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: sort == value ? mono.ink : mono.muted,
                                ),
                              ),
                            ),
                            if (sort == value) const ToneRowCheck(),
                          ],
                        ),
                      ),
                    ),
                  ),
                SizedBox(height: wide ? 8 : 6),
                Text('FILTER', style: context.toneSectionLabel),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final value in [
                      FilesTypeFilter.all,
                      FilesTypeFilter.photos,
                      FilesTypeFilter.documents,
                      FilesTypeFilter.audio,
                      FilesTypeFilter.video,
                    ])
                      ToneChoiceChip(
                        label: switch (value) {
                          FilesTypeFilter.all => 'All files',
                          FilesTypeFilter.photos => 'Photos',
                          FilesTypeFilter.documents => 'Documents',
                          FilesTypeFilter.audio => 'Audio',
                          FilesTypeFilter.video => 'Video',
                          FilesTypeFilter.other => 'Other',
                        },
                        selected: filter == value,
                        onTap: () => sheetSetState(() => filter = value),
                      ),
                  ],
                ),
                SizedBox(height: wide ? 21 : 14),
                ToneButton(
                  label: 'Apply',
                  expand: true,
                  onPressed: () => Navigator.of(sheetContext).pop(
                    _FilesMenuSelection(
                      layout: layout,
                      sort: sort,
                      filter: filter,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                ToneButton(
                  label: 'Cancel',
                  kind: ToneButtonKind.quiet,
                  expand: true,
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ],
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

  Widget _buildViewSegmented() {
    return ToneSegmented<FilesLayout>(
      options: const [
        ToneSelectOption(value: FilesLayout.mosaic, label: 'Mosaic'),
        ToneSelectOption(value: FilesLayout.list, label: 'List'),
        ToneSelectOption(value: FilesLayout.gallery, label: 'Gallery'),
        ToneSelectOption(value: FilesLayout.columns, label: 'Columns'),
      ],
      selected: _layout,
      onSelected: (value) {
        setState(() {
          _layout = value;
          if (value != FilesLayout.columns) {
            _selectedChildEntry = null;
          }
        });
      },
    );
  }

  Widget _buildSearchField({bool inToolbar = false}) {
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final hasPath = !widget.consumerMode || _pathStack.length > 1;
    return Padding(
      padding: inToolbar
          ? const EdgeInsets.only(bottom: 8)
          : EdgeInsets.only(top: wide ? 4 : (hasPath ? 4 : 15), bottom: 8),
      child: ToneField(
        controller: _searchController,
        hint: 'Search this folder',
        prefixGlyph: 'search',
        textInputAction: TextInputAction.search,
        onChanged: (value) {
          setState(() => _searchQuery = value.trim().toLowerCase());
        },
        trailing: _searchQuery.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                constraints: const BoxConstraints.tightFor(
                  width: 44,
                  height: 44,
                ),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
                icon: QuietIcon('x', size: 17, color: context.quietMuted),
              ),
      ),
    );
  }

  Widget _buildPathRow({bool inToolbar = false}) {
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
      padding: EdgeInsets.only(
        top: inToolbar ? 0 : (_selectMode ? 8 : 23),
        bottom: inToolbar ? 8 : (_selectMode ? 2 : 4),
      ),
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
                    const SizedBox(width: 3),
                    QuietGlyph(
                      'chevron-right',
                      size: 13,
                      color: context.quietFaint,
                    ),
                    SizedBox(
                      width:
                          MediaQuery.sizeOf(context).width >=
                              toneSheetBreakpoint
                          ? 18
                          : 15,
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
    required bool isFirst,
    required bool isLast,
  }) {
    final name = entry['name'] as String? ?? '';
    final type = entry['type'] as String? ?? 'file';
    final fullPath = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    final isExtracting = _extracting.contains(fullPath);
    final isFolderLoading = type == 'dir' && _isFolderLoading(fullPath);
    final isSelected = _selectMode && _selectedPaths.contains(fullPath);
    final isPaneSelected =
        !_selectMode &&
        _selectedEntry != null &&
        _selectedEntry!['name'] == name;
    final isFile = type != 'dir';
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final rootFilesTab = widget.consumerMode && _pathStack.length <= 1;
    final rowHeight = _selectMode
        ? 64.0
        : (wide ? (rootFilesTab ? 72.0 : 84.0) : 64.0);
    final thumbSide = wide ? 44.0 : 40.0;

    if (isExtracting) {
      return _listRowShell(
        isFirst: isFirst,
        isLast: isLast,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: wide ? 112 : 104),
          child: _buildExtractingRow(
            entry,
            name,
            fullPath,
            thumbSide: thumbSide,
            wide: wide,
          ),
        ),
      );
    }

    final phoneSelect = _selectMode && !wide;
    final leading = phoneSelect && isFile
        ? ToneCheckbox(
            value: isSelected,
            semanticLabel: name,
            onChanged: (_) => _toggleSelect(fullPath),
          )
        : SizedBox(
            width: thumbSide,
            height: thumbSide,
            child: _buildPreviewBox(
              entry,
              fullPath,
              height: thumbSide,
              tiny: true,
            ),
          );
    final nameSub = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: phoneSelect && isFile ? 14.5 : 15,
            height: 20 / (phoneSelect && isFile ? 14.5 : 15),
            fontWeight: phoneSelect && isFile
                ? FontWeight.w400
                : FontWeight.w500,
            color: mono.ink,
          ),
        ),
        SizedBox(height: wide ? 3 : 1),
        if (isFolderLoading)
          const _TileSkeletonLines(compact: true)
        else
          Text(
            _entrySubtitle(entry),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: phoneSelect && isFile ? 12 : 12.5,
              height: phoneSelect && isFile ? 17 / 12 : 17 / 12.5,
              fontWeight: FontWeight.w400,
              color: mono.muted,
            ),
          ),
      ],
    );

    final tile = Material(
      color: isPaneSelected ? mono.raised : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (_selectMode) {
            if (isFile) {
              _toggleSelect(fullPath);
            } else {
              _pushDir(name);
            }
          } else if (type == 'dir') {
            setState(() {
              _selectedEntry = entry;
              _detailsPaneOpen = true;
            });
            _pushDir(name);
          } else if (_layout == FilesLayout.columns && !wide) {
            unawaited(_showFileSheet(entry, fullPath));
          } else {
            _openFile(name, fullPath, entry);
          }
        },
        onLongPress: type == 'dir'
            ? null
            : () {
                if (!_selectMode) {
                  _enterSelectMode(fullPath);
                }
              },
        child: wide
            ? ConstrainedBox(
                constraints: BoxConstraints(minHeight: rowHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 0, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(
                          top: (rowHeight - thumbSide) / 2,
                        ),
                        child: leading,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 15),
                          child: nameSub,
                        ),
                      ),
                      if (_selectMode && isFile)
                        Padding(
                          padding: EdgeInsets.only(
                            top: (rowHeight - 22) / 2,
                            right: 24,
                          ),
                          child: ToneCheckbox(
                            value: isSelected,
                            semanticLabel: name,
                            onChanged: (_) => _toggleSelect(fullPath),
                          ),
                        )
                      else if (_selectMode && !isFile)
                        Padding(
                          padding: EdgeInsets.only(
                            top: (rowHeight - 16) / 2,
                            right: 28,
                          ),
                          child: const ToneRowChevron(size: 16),
                        )
                      else
                        const SizedBox(width: 48),
                    ],
                  ),
                ),
              )
            : ConstrainedBox(
                constraints: BoxConstraints(minHeight: rowHeight),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    phoneSelect && isFile ? 16 : 14,
                    phoneSelect && isFile ? 6 : 8,
                    _selectMode ? 20 : 4,
                    phoneSelect && isFile ? 10 : 8,
                  ),
                  child: Row(
                    crossAxisAlignment: phoneSelect && isFile
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      phoneSelect && isFile
                          ? Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: leading,
                            )
                          : leading,
                      const SizedBox(width: 12),
                      Expanded(
                        child: phoneSelect && isFile
                            ? Padding(
                                padding: const EdgeInsets.only(top: 5),
                                child: nameSub,
                              )
                            : nameSub,
                      ),
                      // Room for the ⋯ button, which sits outside the merged
                      // row semantics so screen readers can reach it.
                      if (!_selectMode)
                        const SizedBox(width: 48)
                      else if (!isFile) ...[
                        const SizedBox(width: 8),
                        const ToneRowChevron(),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );

    final row = MergeSemantics(
      child: Semantics(
        button: true,
        checked: _selectMode && isFile ? isSelected : null,
        child: tile,
      ),
    );
    final Widget body;
    if (_selectMode) {
      body = row;
    } else {
      body = Stack(
        children: [
          row,
          Positioned(
            top: 0,
            bottom: 0,
            right: wide ? 10 : 6,
            child: Center(child: _entryMenuButton(entry, fullPath)),
          ),
        ],
      );
    }
    return _listRowShell(isFirst: isFirst, isLast: isLast, child: body);
  }

  Widget _listRowShell({
    required bool isFirst,
    required bool isLast,
    required Widget child,
  }) {
    final mono = context.mono;
    final radius = Radius.circular(ToneRadius.card);
    final border = Border(
      left: BorderSide(color: mono.line),
      right: BorderSide(color: mono.line),
      top: isFirst ? BorderSide(color: mono.line) : BorderSide.none,
      bottom: isLast ? BorderSide(color: mono.line) : BorderSide.none,
    );
    final shapeRadius = BorderRadius.vertical(
      top: isFirst ? radius : Radius.zero,
      bottom: isLast ? radius : Radius.zero,
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: mono.surface, borderRadius: shapeRadius),
      foregroundDecoration: BoxDecoration(
        border: border,
        borderRadius: shapeRadius,
      ),
      child: Stack(
        children: [
          child,
          if (!isLast)
            Positioned(
              left: 16,
              right: 0,
              bottom: 0,
              child: Container(height: 1, color: mono.line),
            ),
        ],
      ),
    );
  }

  Widget _buildExtractingRow(
    Map<String, dynamic> entry,
    String name,
    String fullPath, {
    required double thumbSide,
    required bool wide,
  }) {
    final mono = context.mono;
    return Consumer(
      builder: (context, ref, _) {
        final progress = ref.watch(extractProgressControllerProvider);
        final transferSpeed = ref.watch(extractTransferSpeedProvider);
        final summary = _buildExtractProgressSummary(progress, transferSpeed);
        final currentPath = _buildExtractProgressCurrentPath(progress);
        final fraction = progress.bytesTotal > 0 ? progress.fraction : null;
        return Padding(
          padding: EdgeInsets.fromLTRB(14, wide ? 15 : 13, 14, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: thumbSide,
                height: thumbSide,
                child: _buildPreviewBox(
                  entry,
                  fullPath,
                  height: thumbSide,
                  tiny: true,
                ),
              ),
              SizedBox(width: wide ? 16 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 15,
                              height: 20 / 15,
                              fontWeight: FontWeight.w600,
                              color: mono.ink,
                            ),
                          ),
                        ),
                        ToneLink(
                          label: 'Cancel',
                          color: ToneRole.device.accent(
                            Theme.of(context).brightness,
                          ),
                          onTap: _cancelExtract,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11.5,
                        height: 16 / 11.5,
                        color: mono.muted,
                      ),
                    ),
                    SizedBox(height: wide ? 10 : 8),
                    ToneProgressBar(
                      value: fraction ?? 0,
                      indeterminate: fraction == null,
                      role: ToneRole.device,
                      height: 4,
                      backgroundColor: mono.surface,
                      semanticLabel: 'Downloading $name',
                    ),
                    if (currentPath != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        currentPath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 11,
                          height: 15 / 11,
                          color: mono.faint,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDirectoryError(Object error) {
    final friendlyMessage = uiErrorMessage(
      error,
      fallback: 'This version could not be loaded. Check the connection and try again.',
    );
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final mono = context.mono;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, wide ? 30 : 8, 24, wide ? 24 : 90),
      child: AccessibleStatus(
        message: 'Could not open this folder. $friendlyMessage',
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ToneEmptyState(
                  subject: ToneIllustrationSubject.error,
                  title: "Couldn't open this folder",
                  body: friendlyMessage,
                  actionLabel: 'Retry',
                  actionIcon: 'refresh-cw',
                  onAction: _retryCurrentPath,
                  secondaryLabel: 'Details',
                  onSecondary: () =>
                      setState(() => _errorDetailsOpen = !_errorDetailsOpen),
                  maxArtWidth: wide ? 320 : 220,
                ),
                if (_errorDetailsOpen)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: mono.surface,
                        border: Border.all(color: mono.line),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SelectableText(
                        '$error',
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 11.5,
                          height: 1.45,
                          color: mono.muted,
                        ),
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

  String _extensionOf(Map<String, dynamic> entry) {
    final name = entry['name'] as String? ?? '';
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  bool _isImageEntry(Map<String, dynamic> entry) =>
      photoExtensions.contains(_extensionOf(entry));

  String _typeLabel(Map<String, dynamic> entry) {
    if ((entry['type'] as String? ?? '') == 'dir') return 'DIR';
    final ext = _extensionOf(entry);
    if (ext.isEmpty) return 'FILE';
    return ext.length > 4
        ? ext.substring(0, 4).toUpperCase()
        : ext.toUpperCase();
  }

  bool _matchesFilter(Map<String, dynamic> entry) {
    if (_typeFilter == FilesTypeFilter.all) return true;
    if ((entry['type'] as String? ?? '') == 'dir') return false;
    return extensionMatches(_extensionOf(entry), _typeFilter);
  }

  Future<Uint8List?>? _thumbnailFor(
    Map<String, dynamic> entry,
    String fullPath,
  ) {
    if (kIsWeb || !_isImageEntry(entry)) return null;
    final size = (entry['size'] as num?)?.toInt() ?? 0;
    // An image is downloaded in full for its thumbnail.
    if (size <= 0 || size > _maxThumbnailBytes) return null;
    final key = '${widget.snapshotID}|$fullPath';
    // Least recently used first.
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
        widget.repository.id,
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

  String _entryIconName(Map<String, dynamic> entry) {
    if ((entry['type'] as String? ?? '') == 'dir') return 'folder';
    final ext = _extensionOf(entry);
    if (const {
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
    }.contains(ext)) {
      return 'file-text';
    }
    if (photoExtensions.contains(ext)) {
      return 'image';
    }
    return 'file';
  }

  Widget _buildPreviewBox(
    Map<String, dynamic> entry,
    String fullPath, {
    required double height,
    bool tiny = false,
  }) {
    final icon = _entryIconName(entry);
    final radius = tiny ? 8.0 : 10.0;
    final fallback = ToneThumb(
      icon: icon,
      width: double.infinity,
      height: height,
      radius: radius,
    );
    final thumb = _thumbnailFor(entry, fullPath);
    final Widget visual;
    if (thumb == null) {
      visual = fallback;
    } else {
      visual = FutureBuilder<Uint8List?>(
        future: thumb,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null) return fallback;
          return LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : height;
              final side = width > height ? width : height;
              // Decode at tile size (2x covers a 2:1 photo cropped to the
              // tile), not the camera's full resolution.
              final maxDimension =
                  (side * MediaQuery.devicePixelRatioOf(context) * 2).round();
              return ToneThumb(
                icon: icon,
                width: double.infinity,
                height: height,
                radius: radius,
                image: Image(
                  image: boundedImage(MemoryImage(bytes), maxDimension),
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: height,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => fallback,
                ),
              );
            },
          );
        },
      );
    }
    final typeLabel = (entry['type'] as String? ?? '') == 'dir'
        ? 'Folder'
        : (_extensionOf(entry).isEmpty ? 'File' : '${_typeLabel(entry)} file');
    return Semantics(label: typeLabel, child: visual);
  }

  Widget _entryMenuButton(
    Map<String, dynamic> entry,
    String fullPath, {
    bool compact = false,
  }) {
    final name = entry['name'] as String? ?? '';
    // 48 px hit box (WCAG 2.5.8); the glyph keeps its small visual size.
    return Builder(
      builder: (buttonContext) => IconButton(
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        padding: EdgeInsets.zero,
        tooltip: name.isEmpty ? 'More actions' : 'More actions for $name',
        onPressed: () => _showEntryActions(entry, fullPath, buttonContext),
        icon: QuietIcon(
          'ellipsis',
          size: compact ? 18 : 20,
          color: context.mono.faint,
        ),
      ),
    );
  }

  Future<void> _showEntryActions(
    Map<String, dynamic> entry,
    String fullPath,
    BuildContext anchorContext,
  ) async {
    final name = entry['name'] as String? ?? '';
    final isDir = (entry['type'] as String? ?? '') == 'dir';
    final action = await showToneMenu<String>(
      context,
      anchorContext: anchorContext,
      actions: [
        const ToneMenuAction(
          value: 'open',
          icon: 'external-link',
          label: 'Open',
        ),
        ToneMenuAction(
          value: 'share',
          icon: 'share-2',
          label: isDir ? 'Share folder' : 'Share',
        ),
        const ToneMenuAction(
          value: 'recover',
          icon: 'rotate-ccw',
          label: 'Recover this version',
        ),
        const ToneMenuAction(value: 'details', icon: 'info', label: 'Details'),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'open':
        if (isDir) {
          _pushDir(name);
        } else {
          await _openFile(name, fullPath, entry);
        }
      case 'share':
        if (isDir) {
          await _shareFolder(name, fullPath);
        } else {
          await _shareFile(name, fullPath, entry);
        }
      case 'recover':
        await _openRestoreScreen();
      case 'details':
        await _showDetailsSheet(entry, fullPath);
    }
  }

  Future<void> _openRestoreScreen() => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => RestoreScreen(
        repository: widget.repository,
        initialSnapshotId: widget.snapshotID,
      ),
    ),
  );

  /// The details pane of Columns, on a phone. Nothing downloads until Open.
  Future<void> _showFileSheet(
    Map<String, dynamic> entry,
    String fullPath,
  ) async {
    final name = entry['name'] as String? ?? '';
    final action = await showToneSheet<String>(
      context,
      title: name,
      subtitle: '${_entrySubtitle(entry, withYear: true)}\n$fullPath',
      builder: (sheetContext) {
        ToneButton button(
          String label, [
          ToneButtonKind kind = ToneButtonKind.secondary,
        ]) => ToneButton(
          label: label,
          kind: kind,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(label),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 180,
              child: _buildPreviewBox(entry, fullPath, height: 180),
            ),
            const SizedBox(height: 16),
            button('Open', ToneButtonKind.primary),
            const SizedBox(height: 10),
            ToneButtonPair(first: button('Share'), second: button('Recover')),
          ],
        );
      },
    );
    if (!mounted) return;
    switch (action) {
      case 'Open':
        await _openFile(name, fullPath, entry);
      case 'Share':
        await _shareFile(name, fullPath, entry);
      case 'Recover':
        await _recoverFile(entry, fullPath);
    }
  }

  /// Recovers this one file, as the Files tab does. A browser cannot, so it
  /// gets the page for the whole version.
  Future<void> _recoverFile(Map<String, dynamic> entry, String fullPath) async {
    if (widget.isWeb) return _openRestoreScreen();
    try {
      final token = await ref
          .read(backupVersionsServiceProvider)
          .backupToken(_repository.id);
      if (token.isEmpty) throw const LocationsException('UNKNOWN_LOCATION', '');
      if (!mounted) return;
      await showRestoreVersionDialog(
        context,
        ref,
        repository: _repository,
        entry: FileEntry(
          id: fullPath
              .split('/')
              .skip(1)
              .fold(snapshotRootId(token, widget.snapshotID), childLocationId),
          name: entry['name'] as String? ?? '',
          path: '',
          isFolder: false,
          size: _entrySize(entry),
        ),
      );
    } on Object catch (error) {
      debugPrint('[SnapshotBrowser] recover failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    }
  }

  Future<void> _showDetailsSheet(
    Map<String, dynamic> entry,
    String fullPath,
  ) async {
    final name = entry['name'] as String? ?? '';
    final isDir = (entry['type'] as String? ?? '') == 'dir';
    await showToneSheet<void>(
      context,
      title: name,
      subtitle:
          '${isDir ? 'Folder' : _entrySubtitle(entry, withYear: true)}\n$fullPath',
      builder: (sheetContext) => ToneButton(
        label: 'Close',
        kind: ToneButtonKind.quiet,
        expand: true,
        onPressed: () => Navigator.of(sheetContext).pop(),
      ),
    );
  }

  Future<void> _shareFile(
    String name,
    String fullPath,
    Map<String, dynamic> entry,
  ) => _prepareShare(
    fullPath,
    failed: 'Could not prepare file for sharing.',
    share: () async {
      final localPath = await _extractOne(fullPath, entry);
      if (localPath == null || !mounted) return;
      _shareReady(fullPath);
      await _openShare(localPath, name, fullPath);
    },
  );

  Future<void> _shareFolder(String name, String fullPath) => _prepareShare(
    fullPath,
    failed: 'The folder could not be prepared for sharing.',
    share: () async {
      await _ensureConnected();
      if (_disposed) return;
      final result = await _ffiRepository.extractSelection(
        snapshotId: widget.snapshotID,
        paths: [fullPath],
        backupId: widget.repository.id,
      );
      // The engine writes the folder below its own temporary folder, under
      // the whole path it has in the version.
      final extracted = result['dest_path'] as String? ?? '';
      if (extracted.isEmpty) throw StateError('no extracted folder');
      final String zip;
      try {
        final incomplete = IncompleteRestore.from(result);
        if (incomplete != null) {
          if (mounted) {
            showToneToast(
              context,
              message: incomplete.title,
              sub: 'Missing: ${incomplete.names}',
              type: ToneToastType.warning,
            );
          }
          return;
        }
        zip = await zipExtractedFolder(
          p.joinAll([extracted, ...fullPath.split('/').skip(1)]),
          archiveName: '$name.zip',
        );
      } finally {
        await discardExtractedFolder(extracted);
      }
      try {
        _shareReady(fullPath);
        if (mounted) await _openShare(zip, '$name.zip', fullPath);
      } finally {
        await deleteShareFolderOf(zip);
      }
    },
  );

  void _shareReady(String fullPath) {
    if (!mounted) return;
    ref.read(extractProgressControllerProvider.notifier).stopPolling();
    setState(() => _extracting.remove(fullPath));
  }

  /// Shows the item as downloading while [share] gets it out of the version.
  Future<void> _prepareShare(
    String fullPath, {
    required String failed,
    required Future<void> Function() share,
  }) async {
    if (widget.isWeb) {
      _sharingNeedsApp();
      return;
    }
    if (_disposed || _extracting.contains(fullPath)) return;
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    // The engine stops all of them at once, so only one runs.
    if (progressController.isBusy) {
      _downloadNotStarted(uiErrorMessage(transferBusy));
      return;
    }
    final progressWatch = ref.listenManual(
      extractProgressControllerProvider,
      (_, _) {},
    );
    setState(() => _extracting.add(fullPath));
    progressController.startPolling();
    try {
      await share();
    } on Object catch (error) {
      if (!mounted) return;
      final cancelled = _isCancelledTransfer(error);
      showToneToast(
        context,
        message: cancelled
            ? 'Download cancelled'
            : uiErrorMessage(error, fallback: failed),
        type: cancelled ? ToneToastType.info : ToneToastType.error,
      );
    } finally {
      progressWatch.close();
      progressController.stopPolling();
      if (mounted) setState(() => _extracting.remove(fullPath));
    }
  }

  Widget _buildFileCard(
    Map<String, dynamic> entry, {
    required double height,
    required double thumbHeight,
  }) {
    final name = entry['name'] as String? ?? '';
    final isDir = (entry['type'] as String? ?? '') == 'dir';
    final mono = context.mono;
    final fullPath = _fullPath(name);
    final isExtracting = _extracting.contains(fullPath);
    final isSelected = _selectMode && _selectedPaths.contains(fullPath);
    final Widget body;
    if (isExtracting) {
      body = _buildCardProgress(entry, name, height);
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: SizedBox(
              height: thumbHeight,
              width: double.infinity,
              child: _buildPreviewBox(entry, fullPath, height: thumbHeight),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13.5,
                height: 18 / 13.5,
                fontWeight: FontWeight.w600,
                color: mono.ink,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              _entrySubtitle(entry),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 11.5,
                height: 15 / 11.5,
                color: mono.muted,
              ),
            ),
          ),
        ],
      );
    }
    // One labelled button for the card; its ⋯ menu stays a separate button
    // outside the card's semantics.
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              container: true,
              button: true,
              label:
                  '${isDir ? 'Folder' : 'File'} $name, ${_entrySubtitle(entry)}',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(ToneRadius.card),
                  onTap: isExtracting
                      ? null
                      : _selectMode
                      ? () {
                          if (isDir) {
                            _pushDir(name);
                          } else {
                            _toggleSelect(fullPath);
                          }
                        }
                      : () {
                          setState(() {
                            _selectedEntry = entry;
                            _detailsPaneOpen = true;
                          });
                          if (isDir) {
                            _pushDir(name);
                          } else {
                            _openFile(name, fullPath, entry);
                          }
                        },
                  onLongPress: isExtracting || isDir
                      ? null
                      : () {
                          if (!_selectMode) {
                            _enterSelectMode(fullPath);
                          }
                        },
                  child: Container(
                    decoration: BoxDecoration(
                      color: mono.surface,
                      border: Border.all(
                        color: isSelected
                            ? ToneRole.device.accent(
                                Theme.of(context).brightness,
                              )
                            : mono.line,
                      ),
                      borderRadius: BorderRadius.circular(ToneRadius.card),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ExcludeSemantics(child: body),
                  ),
                ),
              ),
            ),
          ),
          if (_selectMode && !isDir && !isExtracting)
            Positioned(
              top: 10,
              left: 10,
              child: ToneCheckbox(
                value: isSelected,
                semanticLabel: name,
                onChanged: (_) => _toggleSelect(fullPath),
              ),
            ),
          if (!_selectMode && !isExtracting)
            Positioned(
              top: 2,
              right: 2,
              child: _entryMenuButton(entry, fullPath, compact: true),
            ),
        ],
      ),
    );
  }

  Widget _buildCardProgress(
    Map<String, dynamic> entry,
    String name,
    double height,
  ) {
    final mono = context.mono;
    return Consumer(
      builder: (context, ref, _) {
        final progress = ref.watch(extractProgressControllerProvider);
        final transferSpeed = ref.watch(extractTransferSpeedProvider);
        final summary = _buildExtractProgressSummary(progress, transferSpeed);
        final fraction = progress.bytesTotal > 0 ? progress.fraction : null;
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13.5,
                        height: 18 / 13.5,
                        fontWeight: FontWeight.w600,
                        color: mono.ink,
                      ),
                    ),
                  ),
                  ToneLink(
                    label: 'Cancel',
                    color: ToneRole.device.accent(Theme.of(context).brightness),
                    onTap: _cancelExtract,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 11.5,
                  height: 16 / 11.5,
                  color: mono.muted,
                ),
              ),
              const SizedBox(height: 10),
              ToneProgressBar(
                value: fraction ?? 0,
                indeterminate: fraction == null,
                role: ToneRole.device,
                height: 4,
                backgroundColor: mono.surface,
                semanticLabel: 'Downloading $name',
              ),
            ],
          ),
        );
      },
    );
  }

  String _fullPath(String name) =>
      _currentPath == '/' ? '/$name' : '$_currentPath/$name';

  Widget _buildMosaic(List<Map<String, dynamic>> entries) {
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final textGrowth = (MediaQuery.textScalerOf(context).scale(1.0) - 1.0)
        .clamp(0.0, 2.0);
    final cardHeight = (wide ? 130.0 : 116.0) + textGrowth * 40;
    final heroHeight = 176.0 + textGrowth * 40;
    final thumbHeight = wide ? 76.0 : 54.0;
    final gap = wide ? 10.0 : 16.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth - gap) / 2;
        final rows = entries.length ~/ 2; // pairs after the hero card
        // Built lazily, a row of two at a time: a folder can hold thousands
        // of files, and building every card also started a thumbnail
        // download for every photo in it, on screen or not.
        final listTop = !wide && (!widget.consumerMode || _pathStack.length > 1)
            ? 8.0
            : 0.0;
        // Keyed by folder: a new folder fades its rows in again, a refresh does not.
        return ToneListFade(
          key: ValueKey(_currentPath),
          child: ListView.builder(
            padding: EdgeInsets.only(top: listTop, bottom: wide ? 24 : 90),
            itemCount: 1 + rows,
            itemBuilder: (context, index) {
              if (index == 0) {
                return _buildFileCard(
                  entries.first,
                  height: heroHeight,
                  thumbHeight: 110,
                );
              }
              final first = 1 + (index - 1) * 2;
              final pair = entries.skip(first).take(2).toList();
              return Padding(
                padding: EdgeInsets.only(top: gap),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < 2; i++) ...[
                      if (i > 0) SizedBox(width: gap),
                      SizedBox(
                        width: cardWidth,
                        child: i < pair.length
                            ? _buildFileCard(
                                pair[i],
                                height: cardHeight,
                                thumbHeight: thumbHeight,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildGallery(List<Map<String, dynamic>> entries) {
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final textGrowth = (MediaQuery.textScalerOf(context).scale(1.0) - 1.0)
        .clamp(0.0, 2.0);
    if (wide) {
      final cardHeight = 190.0 + textGrowth * 40;
      return GridView.builder(
        padding: EdgeInsets.only(bottom: wide ? 24 : 90),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          mainAxisExtent: cardHeight,
        ),
        itemCount: entries.length,
        itemBuilder: (context, index) => _buildFileCard(
          entries[index],
          height: cardHeight,
          thumbHeight: 126,
        ),
      );
    }
    final cardHeight = 232.0 + textGrowth * 40;
    final listTop = (_pathStack.length > 1) ? 8.0 : 0.0;
    return ToneListFade(
      key: ValueKey(_currentPath),
      child: ListView.separated(
        padding: EdgeInsets.only(top: listTop, bottom: wide ? 24 : 90),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) => _buildFileCard(
          entries[index],
          height: cardHeight,
          thumbHeight: 170,
        ),
      ),
    );
  }

  String _joinPath(String dirPath, String name) => _joinDirPath(dirPath, name);

  bool _isDirectoryEntry(Map<String, dynamic> entry) =>
      (entry['type'] as String? ?? '') == 'dir';

  String _dirName(String path) {
    if (path == '/' || path.isEmpty) return '/';
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    return parts.isEmpty ? '/' : parts.last;
  }

  Map<String, dynamic>? _pickPaneEntry(
    List<Map<String, dynamic>> entries, {
    bool preferDirectory = false,
  }) {
    if (entries.isEmpty) return null;
    final selected = _selectedEntry;
    if (selected != null) {
      for (final entry in entries) {
        if (entry['name'] == selected['name']) return entry;
      }
    }
    if (preferDirectory) return entries.first;
    for (final entry in entries) {
      if (!_isDirectoryEntry(entry)) return entry;
    }
    return entries.first;
  }

  Map<String, dynamic>? _resolveChildSelection(
    List<Map<String, dynamic>> childEntries,
  ) {
    if (childEntries.isEmpty) return null;
    final previous = _selectedChildEntry;
    if (previous != null) {
      for (final entry in childEntries) {
        if (entry['name'] == previous['name']) return entry;
      }
    }
    for (final entry in childEntries) {
      if (!_isDirectoryEntry(entry)) return entry;
    }
    return childEntries.first;
  }

  void _loadColumnsChildIfNeeded(Map<String, dynamic> entry) {
    if (!_isDirectoryEntry(entry)) return;
    final name = entry['name'] as String? ?? '';
    if (name.isEmpty) return;
    final childPath = _joinPath(_currentPath, name);
    final key = _cacheKey(childPath);
    if (_loadedEntriesByPath.containsKey(key) ||
        _loadingPaths.contains(key) ||
        _loadErrors.containsKey(key) ||
        _inFlightLoads.containsKey(key)) {
      return;
    }
    unawaited(
      _loadDirectory(childPath)
          .catchError((_) => const <Map<String, dynamic>>[]),
    );
  }

  void _scheduleColumnsChildLoad(Map<String, dynamic> entry) {
    if (!_isDirectoryEntry(entry)) return;
    final name = entry['name'] as String? ?? '';
    if (name.isEmpty) return;
    _scheduleColumnsLoad(_joinPath(_currentPath, name));
  }

  void _scheduleColumnsLoad(String path) {
    final key = _cacheKey(path);
    if (_loadedEntriesByPath.containsKey(key) ||
        _loadingPaths.contains(key) ||
        _loadErrors.containsKey(key) ||
        _inFlightLoads.containsKey(key)) {
      return;
    }
    if (_columnsPrefetchPath == path) return;
    _columnsPrefetchPath = path;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_columnsPrefetchPath == path) _columnsPrefetchPath = null;
      if (!mounted || _disposed || _layout != FilesLayout.columns) return;
      if (_loadedEntriesByPath.containsKey(key) ||
          _loadingPaths.contains(key) ||
          _loadErrors.containsKey(key) ||
          _inFlightLoads.containsKey(key)) {
        return;
      }
      unawaited(
        _loadDirectory(path).catchError((_) => const <Map<String, dynamic>>[]),
      );
    });
  }

  _PaneSelection? _resolvePaneSelection(
    List<Map<String, dynamic>> entries, {
    required bool includeChild,
  }) {
    final selected = _pickPaneEntry(entries, preferDirectory: includeChild);
    if (selected == null) return null;
    if (includeChild && _isDirectoryEntry(selected)) {
      final name = selected['name'] as String? ?? '';
      if (name.isNotEmpty) {
        final childPath = _joinPath(_currentPath, name);
        final childEntries = _loadedEntriesByPath[_cacheKey(childPath)];
        if (childEntries != null && childEntries.isNotEmpty) {
          final childEntry = _resolveChildSelection(childEntries);
          if (childEntry != null) {
            return _PaneSelection(
              entry: selected,
              directoryPath: _currentPath,
              childEntry: childEntry,
              childDirectoryPath: childPath,
            );
          }
        }
      }
    }
    return _PaneSelection(entry: selected, directoryPath: _currentPath);
  }

  Widget _buildColumn({
    required String title,
    required String directoryPath,
    required List<Map<String, dynamic>> entries,
    required ValueChanged<Map<String, dynamic>> onTap,
    Map<String, dynamic>? activeEntry,
    String? activeName,
  }) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.toneSectionLabel,
          ),
        ),
        Expanded(
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: mono.surface,
              border: Border.all(color: mono.line),
              borderRadius: BorderRadius.circular(ToneRadius.card),
            ),
            child: ToneListFade(
              key: ValueKey(directoryPath),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final name = entry['name'] as String? ?? '';
                  final isDir = _isDirectoryEntry(entry);
                  final active = activeEntry != null
                      ? name == activeEntry['name']
                      : activeName != null && name == activeName;
                  final fullPath = _joinPath(directoryPath, name);
                  final isExtracting = _extracting.contains(fullPath);
                  final row = Material(
                    color: active ? mono.raised : Colors.transparent,
                    child: InkWell(
                      onTap: () => onTap(entry),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                SizedBox(
                                  width: 32,
                                  height: 32,
                                  child: _buildPreviewBox(
                                    entry,
                                    fullPath,
                                    height: 32,
                                    tiny: true,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'Inter',
                                          fontSize: 12.5,
                                          height: 17 / 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: mono.ink,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        _entrySubtitle(entry),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'Inter',
                                          fontSize: 11,
                                          height: 15 / 11,
                                          color: mono.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isDir) const ToneRowChevron(size: 14),
                              ],
                            ),
                            if (isExtracting)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 6,
                                  left: 40,
                                ),
                                child: _buildColumnProgress(name),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (index > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Container(height: 1, color: mono.line),
                        ),
                      MergeSemantics(
                        child: Semantics(
                          button: true,
                          selected: active,
                          child: row,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildColumnProgress(String name) {
    final mono = context.mono;
    return Consumer(
      builder: (context, ref, _) {
        final progress = ref.watch(extractProgressControllerProvider);
        final fraction = progress.bytesTotal > 0 ? progress.fraction : null;
        return ToneProgressBar(
          value: fraction ?? 0,
          indeterminate: fraction == null,
          role: ToneRole.device,
          height: 3,
          backgroundColor: mono.raised,
          semanticLabel: 'Downloading $name',
        );
      },
    );
  }

  Widget _buildColumns(List<Map<String, dynamic>> entries) {
    final selected = _pickPaneEntry(entries, preferDirectory: true);
    if (selected == null) return const SizedBox.shrink();
    final selectedIsDir = _isDirectoryEntry(selected);
    if (selectedIsDir) _scheduleColumnsChildLoad(selected);
    final columns = <Widget>[];

    if (_pathStack.length > 1) {
      final parentPath = _pathStack[_pathStack.length - 2];
      final parentEntries = _loadedEntriesByPath[_cacheKey(parentPath)];
      if (parentEntries != null && parentEntries.isNotEmpty) {
        columns.add(
          _buildColumn(
            title: parentPath == '/' ? '/' : friendlyFolderName(parentPath),
            directoryPath: parentPath,
            entries: parentEntries,
            activeName: _dirName(_currentPath),
            onTap: (entry) {
              final name = entry['name'] as String? ?? '';
              if (name.isEmpty) return;
              if (_isDirectoryEntry(entry)) {
                _jumpToPath(_joinPath(parentPath, name));
              } else {
                _jumpToPath(parentPath);
                setState(() {
                  _selectedEntry = entry;
                  _selectedChildEntry = null;
                });
              }
            },
          ),
        );
      }
    }

    columns.add(
      _buildColumn(
        title: _currentPath == '/' ? '/' : friendlyFolderName(_currentPath),
        directoryPath: _currentPath,
        entries: entries,
        activeEntry: selected,
        onTap: (entry) {
          setState(() {
            _selectedEntry = entry;
            _selectedChildEntry = null;
            _detailsPaneOpen = true;
          });
          if (_isDirectoryEntry(entry)) _loadColumnsChildIfNeeded(entry);
        },
      ),
    );

    if (selectedIsDir) {
      final name = selected['name'] as String? ?? '';
      final childPath = _joinPath(_currentPath, name);
      final childEntries = _loadedEntriesByPath[_cacheKey(childPath)];
      if (childEntries != null && childEntries.isNotEmpty) {
        final childSelected = _resolveChildSelection(childEntries);
        columns.add(
          _buildColumn(
            title: name,
            directoryPath: childPath,
            entries: childEntries,
            activeEntry: childSelected,
            onTap: (entry) {
              setState(() {
                _selectedChildEntry = entry;
                _detailsPaneOpen = true;
              });
            },
          ),
        );
      }
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < columns.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: columns[i]),
        ],
      ],
    );
  }

  /// The window has room for the details pane, and this folder shows it.
  bool get _hasDetailsPane =>
      MediaQuery.sizeOf(context).width >= 1100 &&
      !(widget.consumerMode && _pathStack.length <= 1);

  /// The three columns only select. They need the pane, which opens what they
  /// show, and 760 px beside it. A narrower page gets a list under the folders
  /// of [_siblingFolders].
  bool _fitsThreeColumns(double width) =>
      _layout == FilesLayout.columns && _hasDetailsPane && width - 340 >= 760;

  /// The open folder and the ones beside it, or null while there is nothing to
  /// choose from.
  SiblingFolders? _siblingFolders() {
    if (_pathStack.length < 2) return null;
    final parent = _pathStack[_pathStack.length - 2];
    final entries = _loadedEntriesByPath[_cacheKey(parent)];
    if (entries == null) {
      _scheduleColumnsLoad(parent);
      return null;
    }
    if (!identical(entries, _siblingMemoInput) ||
        _sortOption != _siblingMemoOption) {
      _siblingMemoInput = entries;
      _siblingMemoOption = _sortOption;
      _siblingMemoNames = [
        for (final entry in _sortedEntries(entries))
          if (_isDirectoryEntry(entry)) entry['name'] as String? ?? '',
      ];
    }
    final names = _siblingMemoNames;
    final open = names.indexOf(_dirName(_currentPath));
    if (open < 0 || names.length < 2) return null;
    return SiblingFolders(parent: parent, names: names, open: open);
  }

  /// The list, with the folders beside the open one as tabs over it when
  /// Columns has no room for three columns.
  Widget _buildBrowseArea(double width) {
    final threeColumns = _fitsThreeColumns(width);
    final siblings = _layout == FilesLayout.columns && !threeColumns
        ? _siblingFolders()
        : null;
    void open(int index) =>
        _jumpToPath(_joinPath(siblings!.parent, siblings.names[index]));
    // The tabs run to both edges of a phone, over the page's gutters.
    final bleed = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint
        ? 0.0
        : 24.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (siblings != null)
          SizedBox(
            height: 46,
            child: OverflowBox(
              minWidth: width + 2 * bleed,
              maxWidth: width + 2 * bleed,
              child: ToneFolderTabs(
                siblings: siblings,
                onSelect: open,
                gutter: math.max(bleed, 13),
              ),
            ),
          ),
        Expanded(
          child: ToneFolderSwipe(
            folder: _currentPath,
            siblings: siblings,
            onSelect: open,
            child: _buildCurrentDirectoryBody(threeColumns: threeColumns),
          ),
        ),
      ],
    );
  }

  String _entryKindLabel(Map<String, dynamic> entry) {
    if (_isDirectoryEntry(entry)) return 'Folder';
    if (_isImageEntry(entry)) return 'Image';
    final ext = _extensionOf(entry);
    if (ext == 'pdf') return 'PDF';
    if (const {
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
    }.contains(ext)) {
      return 'Document';
    }
    return 'File';
  }

  Widget _factRow(String label, String value) {
    final mono = context.mono;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: mono.line)),
      ),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12.5,
              height: 17 / 12.5,
              color: mono.muted,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12.5,
                height: 17 / 12.5,
                fontWeight: FontWeight.w600,
                color: mono.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaneExtractProgress(
    Map<String, dynamic> entry,
    String fullPath,
  ) {
    final mono = context.mono;
    final name = entry['name'] as String? ?? '';
    return Consumer(
      builder: (context, ref, _) {
        final progress = ref.watch(extractProgressControllerProvider);
        final transferSpeed = ref.watch(extractTransferSpeedProvider);
        final summary = _buildExtractProgressSummary(progress, transferSpeed);
        final fraction = progress.bytesTotal > 0 ? progress.fraction : null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 11.5,
                height: 16 / 11.5,
                color: mono.muted,
              ),
            ),
            const SizedBox(height: 8),
            ToneProgressBar(
              value: fraction ?? 0,
              indeterminate: fraction == null,
              role: ToneRole.device,
              height: 4,
              backgroundColor: mono.surface,
              semanticLabel: 'Downloading $name',
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: ToneLink(
                label: 'Cancel',
                color: ToneRole.device.accent(Theme.of(context).brightness),
                fontSize: 13.5,
                onTap: _cancelExtract,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDetailsPane(
    List<Map<String, dynamic>> entries, {
    required bool threeColumns,
  }) {
    final selection = _resolvePaneSelection(
      entries,
      includeChild: threeColumns,
    );
    if (selection == null) return const SizedBox.shrink();
    final entry = selection.displayedEntry;
    final directoryPath = selection.displayedDirectoryPath;
    final fullPath = selection.displayedPath;
    final name = entry['name'] as String? ?? '';
    final isDir = _isDirectoryEntry(entry);
    final isExtracting = _extracting.contains(fullPath);
    final mono = context.mono;
    return Container(
      width: 320,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 40,
            child: Stack(
              children: [
                Positioned(
                  left: 16,
                  top: 18,
                  child: Text('DETAILS', style: context.toneSectionLabel),
                ),
                Positioned(
                  right: 9,
                  top: 3,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: IconButton(
                      tooltip: 'Close details',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 44,
                        height: 44,
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _detailsPaneOpen = false),
                      icon: QuietGlyph('x', size: 18, color: mono.muted),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 150,
                    width: double.infinity,
                    child: _buildPreviewBox(entry, fullPath, height: 150),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 15,
                      height: 20 / 15,
                      fontWeight: FontWeight.w600,
                      color: mono.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _entrySubtitle(entry),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12.5,
                      height: 17 / 12.5,
                      color: mono.muted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(height: 1, color: mono.line),
                  const SizedBox(height: 12),
                  Text('PATH', style: context.toneSectionLabel),
                  const SizedBox(height: 6),
                  SelectableText(
                    fullPath,
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 11.5,
                      height: 17 / 11.5,
                      color: mono.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _factRow('Type', _entryKindLabel(entry)),
                  _factRow('Modified', _fmtEntryDate(entry) ?? '—'),
                  _factRow('Version', widget.snapshotLabel),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: isExtracting
                ? _buildPaneExtractProgress(entry, fullPath)
                : ToneButton(
                    label: isDir ? 'Open folder' : 'Recover file',
                    kind: ToneButtonKind.secondary,
                    height: 44,
                    expand: true,
                    onPressed: () {
                      if (isDir) {
                        if (directoryPath == _currentPath) {
                          _pushDir(name);
                        } else {
                          _jumpToPath(_joinPath(directoryPath, name));
                        }
                      } else {
                        if (directoryPath != _currentPath) {
                          _jumpToPath(directoryPath);
                        }
                        unawaited(_openFile(name, fullPath, entry));
                      }
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectoryContent(
    List<Map<String, dynamic>> entries, {
    required bool threeColumns,
  }) {
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    Widget emptyState({
      required ToneIllustrationSubject subject,
      required String title,
      required String body,
    }) {
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(8, wide ? 30 : 0, 8, wide ? 24 : 90),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ToneEmptyState(
              subject: subject,
              title: title,
              body: body,
              maxArtWidth: wide ? 320 : 220,
            ),
          ),
        ),
      );
    }

    Widget withDetailsPane(
      Widget body,
      List<Map<String, dynamic>> paneEntries,
    ) {
      final showPane =
          _hasDetailsPane &&
          !_selectMode &&
          _detailsPaneOpen &&
          paneEntries.isNotEmpty;
      if (!showPane) return body;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: body),
          const SizedBox(width: 20),
          SizedBox(
            width: 320,
            child: _buildDetailsPane(paneEntries, threeColumns: threeColumns),
          ),
        ],
      );
    }

    if (entries.isEmpty) {
      return emptyState(
        subject: ToneIllustrationSubject.files,
        title: 'This folder is empty',
        body: 'Nothing was backed up from this location.',
      );
    }

    final sorted = _searchMatches(_sortedEntries(entries));
    if (sorted.isEmpty) {
      return withDetailsPane(
        emptyState(
          subject: ToneIllustrationSubject.search,
          title: 'No files match',
          body: 'Try a different name or clear the search.',
        ),
        entries,
      );
    }

    var visible = sorted.where(_matchesFilter).toList();
    if (visible.isEmpty) {
      return withDetailsPane(
        emptyState(
          subject: ToneIllustrationSubject.search,
          title: 'No files match',
          body: _typeFilter == FilesTypeFilter.all
              ? 'Try a different name or clear the search.'
              : 'Try another filter or clear the search.',
        ),
        sorted,
      );
    }
    if (_typeFilter != FilesTypeFilter.all && _isImageEntry(visible.first)) {
      // Keep the selected entry valid when a filter hides it.
      _selectedEntry = null;
    }
    Widget buildList() {
      final listTop =
          !wide &&
              !_selectMode &&
              (!widget.consumerMode || _pathStack.length > 1)
          ? 8.0
          : 0.0;
      return ToneListFade(
        key: ValueKey(_currentPath),
        child: ListView.builder(
          padding: EdgeInsets.only(top: listTop, bottom: wide ? 24 : 90),
          itemCount: visible.length,
          itemBuilder: (context, index) => _buildListTile(
            visible[index],
            isFirst: index == 0,
            isLast: index == visible.length - 1,
          ),
        ),
      );
    }

    if (_selectMode) {
      return buildList();
    }
    final Widget body = switch (_layout) {
      FilesLayout.mosaic => _buildMosaic(visible),
      FilesLayout.list => buildList(),
      FilesLayout.gallery => _buildGallery(visible),
      FilesLayout.columns =>
        threeColumns ? _buildColumns(visible) : buildList(),
    };
    return withDetailsPane(body, visible);
  }

  Widget _buildDirectorySkeleton() {
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    switch (_layout) {
      case FilesLayout.mosaic:
      case FilesLayout.gallery:
        return const ToneSkeletonGrid(count: 8, aspectRatio: 1.45);
      case FilesLayout.list:
      case FilesLayout.columns:
        final skeletonTop =
            !wide && (!widget.consumerMode || _pathStack.length > 1)
            ? 8.0
            : 0.0;
        return SingleChildScrollView(
          padding: EdgeInsets.only(top: skeletonTop, bottom: wide ? 24 : 90),
          child: ToneSkeleton(rows: wide ? 8 : 6, rowHeight: wide ? 84 : 64),
        );
    }
  }

  TransferRequest? _pausedForScreen(TransferRequest? paused) {
    if (paused == null || paused.kind != TransferKinds.extractSelection) {
      return null;
    }
    if (paused.snapshotId != widget.snapshotID) return null;
    return paused;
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
    final pausedHere = _pausedForScreen(ref.watch(extractPausedProvider));
    final showSelectionBar =
        (_selectMode && _selectedPaths.isNotEmpty) || pausedHere != null;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final phonePillBottom = 64.0 + (safeBottom > 12 ? safeBottom : 12.0) + 10.0;
    // Inside the tab shell its ActivityPill already floats every running job.
    final inShell =
        Navigator.of(context) != Navigator.of(context, rootNavigator: true);
    final showJobPill =
        !inShell &&
        _extractingSelection &&
        !_selectMode &&
        _activeSelectionCount > 0;
    final showPath = !widget.consumerMode || _pathStack.length > 1;
    final showSearch = widget.consumerMode;
    final rootFilesTab = widget.consumerMode && _pathStack.length <= 1;
    final paneReserved =
        wide &&
            !_selectMode &&
            !rootFilesTab &&
            _detailsPaneOpen &&
            currentEntries != null &&
            currentEntries.isNotEmpty
        ? 340.0
        : 0.0;

    final navigation = LayoutBuilder(
      builder: (context, constraints) {
        final threePart = wide && constraints.maxWidth >= 980;
        if (threePart) {
          if (showPath && showSearch) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(width: 304, child: _buildPathRow(inToolbar: true)),
                const SizedBox(width: 16),
                SizedBox(width: 380, child: _buildSearchField(inToolbar: true)),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SizedBox(width: 360, child: _buildViewSegmented()),
                ),
              ],
            );
          }
          if (showPath) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: _buildPathRow(inToolbar: true)),
                const SizedBox(width: 16),
                SizedBox(width: 360, child: _buildViewSegmented()),
              ],
            );
          }
          if (showSearch) {
            return _buildSearchField(inToolbar: true);
          }
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showPath) _buildPathRow(),
            if (showSearch) _buildSearchField(),
          ],
        );
      },
    );

    final page = QuietPage(
      maxWidth: widget.consumerMode ? 1200 : 1040,
      vertical: 40,
      scrollable: false,
      // Only the selection bar shows extract progress, which updates every
      // 300 ms; watch it here so the folder listing does not rebuild.
      bottom: showSelectionBar
          ? Consumer(
              builder: (context, ref, _) => _buildSelectionBar(
                ref.watch(extractProgressControllerProvider),
                ref.watch(extractTransferSpeedProvider),
                _pausedForScreen(ref.watch(extractPausedProvider)),
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.consumerMode && !_selectMode)
            _buildConsumerHeader(context)
          else if (_selectMode)
            _buildSelectionHeader(context, currentEntries)
          else
            _buildPushedHeader(context, hasSelectableFiles),
          Padding(
            padding: widget.consumerMode && wide
                ? EdgeInsets.only(top: rootFilesTab ? 27 : 39, bottom: 16)
                : EdgeInsets.zero,
            child: navigation,
          ),
          if (_reconnectBannerVisible && _reconnectLabel() != null)
            Padding(
              padding: EdgeInsets.only(top: 4, bottom: 12, right: paneReserved),
              child: ToneBanner(
                role: ToneRole.amber,
                title: 'Reconnect Cloud Account',
                body: _reconnectBody,
                actionLabel: 'Reconnect',
                onAction: () => unawaited(_openReconnectSheet()),
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  _buildBrowseArea(constraints.maxWidth),
            ),
          ),
        ],
      ),
    );

    final inlineJobIds = <String>[
      if (_extracting.isNotEmpty || _extractingSelection || pausedHere != null)
        'extract',
    ];
    return InlineJobRegistration(
      jobIds: inlineJobIds,
      child: PopScope(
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
        child: Stack(
          children: [
            page,
            if (showJobPill)
              Positioned(
                left: wide ? null : 24,
                right: wide ? 30 : 24,
                bottom: wide ? 34 : phonePillBottom,
                width: wide ? 342 : null,
                child: _buildJobPill(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPushedHeader(BuildContext context, bool hasSelectableFiles) {
    final onBack = _pathStack.length > 1
        ? _onPop
        : () => Navigator.of(context).maybePop();
    final repository = Text(
      _repository.name,
      style: context.toneBody.copyWith(fontSize: 13.5),
    );
    final select = ToneLink(
      label: 'Select',
      color: ToneRole.device.accent(Theme.of(context).brightness),
      onTap: hasSelectableFiles ? _enterSelectMode : null,
    );
    final menu = IconButton(
      tooltip: 'View, sort and filter',
      onPressed: _showFilesMenu,
      icon: QuietIcon('ellipsis', size: 22, color: context.mono.ink),
      visualDensity: VisualDensity.compact,
    );
    // On a phone the files start higher: the actions share the title's lines.
    if (MediaQuery.sizeOf(context).width < toneSheetBreakpoint) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.snapshotLabel,
                  style: context.toneCardTitle.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              menu,
              QuietBackRow(onBack: onBack),
            ],
          ),
          Row(
            children: [
              Expanded(child: repository),
              select,
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Spacer(),
            // Same lift as the shared pushed header (tone_pushed_header):
            // QuietBackRow centres its glyph in the 48 px target, the designs
            // draw the arrow 48 px above the title, so the glyph moves up 16
            // while the layout size stays put.
            Transform.translate(
              offset: const Offset(0, -16),
              child: QuietBackRow(onBack: onBack),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.snapshotLabel, style: context.tonePushedTitle),
                  const SizedBox(height: 6),
                  repository,
                ],
              ),
            ),
            Padding(padding: const EdgeInsets.only(top: 7), child: select),
            const SizedBox(width: 4),
            menu,
          ],
        ),
      ],
    );
  }

  Widget _buildSelectionHeader(
    BuildContext context,
    List<Map<String, dynamic>>? currentEntries,
  ) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final accent = ToneRole.device.accent(brightness);
    if (wide) {
      return SizedBox(
        height: 65,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.snapshotLabel, style: context.toneTabTitle),
                const SizedBox(height: 10),
                Text(
                  _repository.name,
                  style: context.toneBody.copyWith(fontSize: 13),
                ),
              ],
            ),
            if (currentEntries != null)
              Positioned(
                right: 224,
                top: 12,
                child: InkWell(
                  onTap: () => _selectAll(currentEntries),
                  child: Text(
                    'Select all',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      height: 20 / 13,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ),
              ),
            Positioned(
              right: 64,
              top: 12,
              child: InkWell(
                onTap: _exitSelectMode,
                child: Text(
                  'Cancel',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    height: 20 / 13,
                    fontWeight: FontWeight.w600,
                    color: mono.muted,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 10,
              child: ToneTapTarget(
                minSize: 44,
                layoutWidth: 18,
                layoutHeight: 18,
                child: Semantics(
                  button: true,
                  label: 'Exit selection',
                  onTap: _exitSelectMode,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: _exitSelectMode,
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: QuietGlyph(
                        'arrow-left',
                        size: 18,
                        color: mono.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 23,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (currentEntries != null)
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: InkWell(
                              onTap: () => _selectAll(currentEntries),
                              child: Text(
                                'Select all',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 13,
                                  height: 20 / 13,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(width: 26),
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: InkWell(
                        onTap: _exitSelectMode,
                        child: Text(
                          'Cancel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 13,
                            height: 20 / 13,
                            fontWeight: FontWeight.w600,
                            color: mono.muted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ToneTapTarget(
                      minSize: 44,
                      layoutWidth: 18,
                      layoutHeight: 18,
                      child: Semantics(
                        button: true,
                        label: 'Exit selection',
                        onTap: _exitSelectMode,
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: _exitSelectMode,
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: QuietGlyph(
                              'arrow-left',
                              size: 18,
                              color: mono.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 25),
        Text(widget.snapshotLabel, style: context.tonePushedTitle),
        const SizedBox(height: 9),
        Text(
          _repository.name,
          style: context.toneBody.copyWith(fontSize: 13.5),
        ),
      ],
    );
  }

  Widget _buildJobPill() {
    return Consumer(
      builder: (context, ref, _) {
        final mono = context.mono;
        final progress = ref.watch(extractProgressControllerProvider);
        final fraction = progress.bytesTotal > 0 ? progress.fraction : null;
        final count = _activeSelectionCount;
        final title = 'Downloading $count ${count == 1 ? 'file' : 'files'}';
        return Semantics(
          button: true,
          label: title,
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: mono.tab,
              borderRadius: BorderRadius.circular(ToneRadius.pill),
              border: Border.all(color: mono.line),
              boxShadow: context.toneFloatShadow,
            ),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () {
                    if (_selectedPaths.isNotEmpty) {
                      setState(() => _selectMode = true);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        const ToneTile(
                          icon: 'download',
                          role: ToneRole.device,
                          size: 34,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 14,
                                  height: 18 / 14,
                                  fontWeight: FontWeight.w600,
                                  color: mono.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              ToneProgressBar(
                                value: fraction ?? 0,
                                indeterminate: fraction == null,
                                role: ToneRole.device,
                                height: 4,
                                backgroundColor: mono.tab,
                                semanticLabel: 'Downloading selected files',
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        QuietGlyph('chevron-up', size: 18, color: mono.muted),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSelectionBar(
    ExtractProgress extractProgress,
    double extractTransferSpeed,
    TransferRequest? paused,
  ) {
    final pausedMode = paused != null;
    final count = pausedMode ? paused.paths.length : _selectedPaths.length;
    final countLabel = _selectionCountLabel(count);
    final currentPath = _buildExtractProgressCurrentPath(extractProgress);
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final summary = _buildExtractProgressSummary(
      extractProgress,
      extractTransferSpeed,
    );
    final pausedLabel = Text(
      'Paused',
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 13.5,
        height: 20 / 13.5,
        fontWeight: FontWeight.w600,
        color: ToneRole.amber.accent(brightness),
      ),
    );
    final progressDetails = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          summary,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 11.5,
            height: 16 / 11.5,
            color: mono.muted,
          ),
        ),
        if (currentPath != null) ...[
          SizedBox(height: wide ? 4 : 3),
          Text(
            currentPath,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 11,
              height: 15 / 11,
              color: mono.faint,
            ),
          ),
        ],
      ],
    );
    final cancel = ToneLink(
      label: 'Cancel',
      color: ToneRole.device.accent(brightness),
      fontSize: 13.5,
      onTap: pausedMode ? _cancelPausedExtract : _cancelSelectionExtract,
      padding: EdgeInsets.symmetric(vertical: wide ? 2 : 0, horizontal: 0),
    );

    return Container(
      padding: EdgeInsets.fromLTRB(
        wide ? 0 : 24,
        wide ? 12 : 10,
        wide ? 0 : 24,
        wide ? 26 : 108,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: mono.line)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Semantics(
                    liveRegion: true,
                    label: '$count ${count == 1 ? 'file' : 'files'} selected',
                    child: ExcludeSemantics(
                      child: Text(
                        countLabel,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w600,
                          color: mono.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 150,
                child: pausedMode
                    ? ToneButton(
                        label: 'Resume',
                        icon: 'play',
                        kind: ToneButtonKind.secondary,
                        height: 44,
                        onPressed: _extractingSelection ? null : _resumeExtract,
                        expand: true,
                      )
                    : ToneButton(
                        label: 'Download',
                        loading: _extractingSelection,
                        height: 44,
                        onPressed: _extractingSelection
                            ? null
                            : _extractSelected,
                        expand: true,
                      ),
              ),
            ],
          ),
          if (pausedMode) ...[
            const SizedBox(height: 6),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [cancel, const SizedBox(width: 16), pausedLabel],
              )
            else ...[
              cancel,
              const SizedBox(height: 2),
              pausedLabel,
            ],
          ] else if (_extractingSelection) ...[
            SizedBox(height: wide ? 12 : 4),
            ToneProgressBar(
              value: extractProgress.bytesTotal > 0
                  ? extractProgress.fraction
                  : 0,
              indeterminate: extractProgress.bytesTotal <= 0,
              role: ToneRole.device,
              height: 4,
              backgroundColor: mono.canvas,
              semanticLabel: 'Downloading selected files',
            ),
            const SizedBox(height: 8),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  cancel,
                  const SizedBox(width: 16),
                  Expanded(child: progressDetails),
                ],
              )
            else ...[
              cancel,
              const SizedBox(height: 2),
              progressDetails,
            ],
          ],
        ],
      ),
    );
  }
}

String _joinDirPath(String dirPath, String name) {
  if (dirPath == '/' || dirPath.isEmpty) return '/$name';
  return '$dirPath/$name';
}

class _PaneSelection {
  const _PaneSelection({
    required this.entry,
    required this.directoryPath,
    this.childEntry,
    this.childDirectoryPath,
  });

  final Map<String, dynamic> entry;
  final String directoryPath;
  final Map<String, dynamic>? childEntry;
  final String? childDirectoryPath;

  Map<String, dynamic> get displayedEntry => childEntry ?? entry;

  String get displayedDirectoryPath => childEntry != null
      ? (childDirectoryPath ?? directoryPath)
      : directoryPath;

  String get displayedPath {
    final name = displayedEntry['name'] as String? ?? '';
    if (name.isEmpty) return displayedDirectoryPath;
    return _joinDirPath(displayedDirectoryPath, name);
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
    final tone = context.mono.raised;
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

class _PathSegment extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _PathSegment({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 13,
        height: 18 / 13,
        fontWeight: onTap == null ? FontWeight.w600 : FontWeight.w400,
        color: onTap == null ? mono.ink : mono.muted,
      ),
    );

    if (onTap == null) {
      return SizedBox(
        height: 22,
        child: Align(alignment: Alignment.topLeft, child: text),
      );
    }

    return ToneTapTarget(
      minSize: 44,
      layoutHeight: 22,
      child: Semantics(
        button: true,
        label: 'Open $label',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 22,
            child: Align(alignment: Alignment.topLeft, child: text),
          ),
        ),
      ),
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
  final FilesTypeFilter filter;
}
