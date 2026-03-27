import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_file/open_file.dart';

import '../../../core/ffi/repository.dart';

enum SnapshotBrowserViewType { list, compact, grid }

enum SnapshotBrowserSortOption { nameAsc, nameDesc, sizeAsc, sizeDesc }

/// Browses the contents of a single restic snapshot stored in an rclone
/// backend.  The tree is navigated lazily — each directory is fetched on
/// demand via [FFIRepository.listDir].
class SnapshotBrowserScreen extends ConsumerStatefulWidget {
  final String snapshotID;
  final String password;
  final String snapshotLabel; // short human-readable id for the AppBar

  const SnapshotBrowserScreen({
    super.key,
    required this.snapshotID,
    required this.password,
    required this.snapshotLabel,
  });

  @override
  ConsumerState<SnapshotBrowserScreen> createState() =>
      _SnapshotBrowserScreenState();
}

class _SnapshotBrowserScreenState extends ConsumerState<SnapshotBrowserScreen> {
  static const _maxParallelFolderPrefetches = 4;

  // Stack of directory paths; '/' is the root.
  final List<String> _pathStack = ['/'];

  // Cache: snapshot|path -> entries (avoids re-fetching on back navigation).
  final Map<String, Future<List<Map<String, dynamic>>>> _cache = {};
  final Map<String, List<Map<String, dynamic>>> _resolvedEntries = {};
  final Set<String> _prefetchInFlight = {};
  final Set<String> _folderSkeletons = {};
  final ListQueue<({String key, String path})> _prefetchQueue = ListQueue();
  int _activePrefetches = 0;

  String get _currentPath => _pathStack.last;

  // Tracks which file is being extracted so we can show a per-tile spinner.
  final Set<String> _extracting = {};
  SnapshotBrowserViewType _viewType = SnapshotBrowserViewType.list;
  SnapshotBrowserSortOption _sortOption = SnapshotBrowserSortOption.nameAsc;

  @override
  void didUpdateWidget(covariant SnapshotBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshotID != widget.snapshotID) {
      _invalidateSnapshotCache(oldWidget.snapshotID);
      _pathStack
        ..clear()
        ..add('/');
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
    _cache.removeWhere((key, _) => key.startsWith(prefix));
    _resolvedEntries.removeWhere((key, _) => key.startsWith(prefix));
    _prefetchInFlight.removeWhere((key) => key.startsWith(prefix));
    _folderSkeletons.removeWhere((key) => key.startsWith(prefix));
    _prefetchQueue.removeWhere((item) => item.key.startsWith(prefix));
  }

  void _invalidateCurrentPathCache() {
    final normalized = _normalizePath(_currentPath);
    final prefix = '$normalized/';
    _cache.removeWhere((key, _) {
      if (!key.startsWith('${widget.snapshotID}|')) {
        return false;
      }
      final path = key.substring(widget.snapshotID.length + 1);
      return path == normalized || path.startsWith(prefix);
    });
    _resolvedEntries.removeWhere((key, _) {
      if (!key.startsWith('${widget.snapshotID}|')) {
        return false;
      }
      final path = key.substring(widget.snapshotID.length + 1);
      return path == normalized || path.startsWith(prefix);
    });
    _prefetchInFlight.removeWhere((key) {
      if (!key.startsWith('${widget.snapshotID}|')) {
        return false;
      }
      final path = key.substring(widget.snapshotID.length + 1);
      return path == normalized || path.startsWith(prefix);
    });
    _folderSkeletons.removeWhere((key) {
      if (!key.startsWith('${widget.snapshotID}|')) {
        return false;
      }
      final path = key.substring(widget.snapshotID.length + 1);
      return path == normalized || path.startsWith(prefix);
    });
    _prefetchQueue.removeWhere((item) {
      if (!item.key.startsWith('${widget.snapshotID}|')) {
        return false;
      }
      final path = item.key.substring(widget.snapshotID.length + 1);
      return path == normalized || path.startsWith(prefix);
    });
  }

  Future<List<Map<String, dynamic>>> _listDir(String path) {
    final normalizedPath = _normalizePath(path);
    final key = _cacheKey(normalizedPath);
    final cachedEntries = _resolvedEntries[key];
    if (cachedEntries != null) {
      return Future.value(cachedEntries);
    }
    return _cache.putIfAbsent(
      key,
      () => ref
          .read(ffiRepositoryProvider)
          .listDir(widget.snapshotID, normalizedPath, widget.password)
          .then((entries) {
            _resolvedEntries[key] = entries;
            _prefetchChildDirs(normalizedPath, entries);
            return entries;
          }).catchError((error) {
            _cache.remove(key);
            throw error;
          }),
    );
  }

  void _prefetchChildDirs(
    String parentPath,
    List<Map<String, dynamic>> entries,
  ) {
    var shouldRebuild = false;
    for (final entry in entries) {
      if ((entry['type'] as String? ?? '') != 'dir') continue;
      final name = entry['name'] as String? ?? '';
      if (name.isEmpty) continue;
      final childPath = parentPath == '/' ? '/$name' : '$parentPath/$name';
      final normalizedChildPath = _normalizePath(childPath);
      final key = _cacheKey(normalizedChildPath);
      final alreadyQueued = _prefetchQueue.any((item) => item.key == key);
      if (_cache.containsKey(key) || _prefetchInFlight.contains(key) || alreadyQueued) {
        continue;
      }
      _folderSkeletons.add(key);
      _prefetchQueue.add((key: key, path: normalizedChildPath));
      shouldRebuild = true;
    }

    _drainPrefetchQueue();
    if (shouldRebuild && mounted) {
      setState(() {});
    }
  }

  void _drainPrefetchQueue() {
    while (_activePrefetches < _maxParallelFolderPrefetches &&
        _prefetchQueue.isNotEmpty) {
      final next = _prefetchQueue.removeFirst();
      if (_cache.containsKey(next.key) || _prefetchInFlight.contains(next.key)) {
        continue;
      }

      _activePrefetches += 1;
      _prefetchInFlight.add(next.key);
      final future = ref
          .read(ffiRepositoryProvider)
          .listDir(widget.snapshotID, next.path, widget.password)
          .then((childEntries) {
            _resolvedEntries[next.key] = childEntries;
            _prefetchChildDirs(next.path, childEntries);
            _prefetchInFlight.remove(next.key);
            _folderSkeletons.remove(next.key);
            _activePrefetches -= 1;
            if (mounted) {
              setState(() {});
            }
            _drainPrefetchQueue();
            return childEntries;
          }).catchError((error) {
            _prefetchInFlight.remove(next.key);
            _folderSkeletons.remove(next.key);
            _cache.remove(next.key);
            _activePrefetches -= 1;
            if (mounted) {
              setState(() {});
            }
            _drainPrefetchQueue();
            throw error;
          });
      _cache[next.key] = future;
    }
  }

  bool _isFolderLoading(String fullPath) {
    return _folderSkeletons.contains(_cacheKey(fullPath));
  }

  Future<void> _pushDir(String name) async {
    final next = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    final nextKey = _cacheKey(next);
    final cachedEntries = _resolvedEntries[nextKey];
    if (cachedEntries != null) {
      _prefetchChildDirs(next, cachedEntries);
      if (mounted) {
        setState(() => _pathStack.add(next));
      }
      return;
    }

    try {
      await _listDir(next);
      if (!mounted) return;
      setState(() => _pathStack.add(next));
    } on Exception catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to open folder: $error')),
      );
    }
  }

  bool _onPop() {
    if (_pathStack.length > 1) {
      setState(() => _pathStack.removeLast());
      return false;
    }
    return true;
  }

  Future<void> _openFile(String name, String fullPath) async {
    setState(() => _extracting.add(fullPath));
    try {
      final localPath = await ref
          .read(ffiRepositoryProvider)
          .extractFile(widget.snapshotID, fullPath, widget.password);

      if (!mounted) return;

      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
      if (_isImage(ext)) {
        await _showImagePreview(localPath, name);
      } else {
        final result = await OpenFile.open(localPath);
        if (result.type != ResultType.done && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Cannot open file: ${result.message}')),
          );
        }
      }
    } on Exception catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to extract file: $error')));
    } finally {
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

  Future<void> _showImagePreview(String localPath, String name) async {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.black87,
        insetPadding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              title: Text(
                name,
                style: const TextStyle(fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
              backgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            Flexible(
              child: InteractiveViewer(
                child: Image.file(
                  File(localPath),
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Could not render image: $error',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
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

  Color _colorFor(Map<String, dynamic> entry, ColorScheme cs) {
    final type = entry['type'] as String? ?? '';
    if (type == 'dir') return cs.primary;
    final name = entry['name'] as String? ?? '';
    if (!name.contains('.')) return cs.onSurface;
    final ext = name.split('.').last.toLowerCase();
    if (_isImage(ext)) return Colors.green;
    if (const {'mp4', 'mov', 'mkv', 'avi', 'webm'}.contains(ext)) {
      return Colors.purple;
    }
    if (const {'pdf'}.contains(ext)) return Colors.red;
    return cs.onSurface.withValues(alpha: 0.7);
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

  Widget _buildViewSwitcher(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final type in SnapshotBrowserViewType.values)
            _ViewToggleButton(
              icon: switch (type) {
                SnapshotBrowserViewType.list => Icons.view_agenda_rounded,
                SnapshotBrowserViewType.compact => Icons.reorder_rounded,
                SnapshotBrowserViewType.grid => Icons.grid_view_rounded,
              },
              selected: _viewType == type,
              onTap: () => setState(() => _viewType = type),
            ),
        ],
      ),
    );
  }

  Widget _buildPathRow(ColorScheme cs, ThemeData theme) {
    final segments = _currentPath == '/'
        ? const <String>[]
        : _currentPath
              .split('/')
              .where((segment) => segment.isNotEmpty)
              .toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Row(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.of(context).pop(),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.folder_open_rounded,
                size: 18,
                color: cs.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _PathSegment(
                    label: '/',
                    onTap: _pathStack.length > 1
                        ? () => setState(
                            () => _pathStack.removeRange(1, _pathStack.length),
                          )
                        : null,
                  ),
                  for (var index = 0; index < segments.length; index++) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 15,
                        color: cs.onSurface.withValues(alpha: 0.36),
                      ),
                    ),
                    _PathSegment(
                      label: segments[index],
                      onTap: index == segments.length - 1
                          ? null
                          : () {
                              setState(() {
                                _pathStack.removeRange(
                                  index + 2,
                                  _pathStack.length,
                                );
                              });
                            },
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
                          size: 18,
                          color: option == _sortOption
                              ? cs.primary
                              : cs.onSurface.withValues(alpha: 0.55),
                        ),
                        const SizedBox(width: 10),
                        Text(_sortLabel(option)),
                      ],
                    ),
                  ),
                )
                .toList(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.swap_vert_rounded,
                    size: 16,
                    color: cs.onSurface.withValues(alpha: 0.68),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _sortLabel(_sortOption),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurface.withValues(alpha: 0.72),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildListTile(
    Map<String, dynamic> entry,
    ColorScheme cs, {
    required bool compact,
  }) {
    final name = entry['name'] as String? ?? '';
    final type = entry['type'] as String? ?? 'file';
    final fullPath = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    final icon = _iconFor(entry);
    final color = _colorFor(entry, cs);
    final isExtracting = _extracting.contains(fullPath);
    final isFolderLoading = type == 'dir' && _isFolderLoading(fullPath);

    return Material(
      color: Colors.transparent,
      child: ListTile(
        dense: compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        contentPadding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 12,
          vertical: compact ? 2 : 6,
        ),
        leading: Container(
          width: compact ? 34 : 40,
          height: compact ? 34 : 40,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Icon(
              isExtracting ? Icons.more_horiz_rounded : icon,
              color: color,
              size: compact ? 18 : 20,
            ),
          ),
        ),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: isFolderLoading
          ? const _TileSkeletonLines(compact: true)
          : type == 'dir'
          ? const Text('Folder')
          : Text(_fmtSize(entry['size'])),
        trailing: type == 'dir'
          ? isFolderLoading
            ? const _TileTrailingSkeleton()
            : Icon(
              Icons.chevron_right_rounded,
              color: cs.onSurface.withValues(alpha: 0.35),
              )
            : Text(
                _fmtSize(entry['size']),
                style: TextStyle(
                  color: cs.onSurface.withValues(alpha: 0.52),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
        onTap: isExtracting
            ? null
            : () {
                if (type == 'dir') {
                  _pushDir(name);
                } else {
                  _openFile(name, fullPath);
                }
              },
      ),
    );
  }

  Widget _buildGridTile(Map<String, dynamic> entry, ColorScheme cs) {
    final name = entry['name'] as String? ?? '';
    final type = entry['type'] as String? ?? 'file';
    final fullPath = _currentPath == '/' ? '/$name' : '$_currentPath/$name';
    final icon = _iconFor(entry);
    final color = _colorFor(entry, cs);
    final isExtracting = _extracting.contains(fullPath);
    final isFolderLoading = type == 'dir' && _isFolderLoading(fullPath);

    return Material(
      color: cs.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: isExtracting
            ? null
            : () {
                if (type == 'dir') {
                  _pushDir(name);
                } else {
                  _openFile(name, fullPath);
                }
              },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: Icon(
                    isExtracting ? Icons.more_horiz_rounded : icon,
                    color: color,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              if (isFolderLoading)
                const _TileSkeletonLines(compact: false)
              else
                Text(
                  type == 'dir' ? 'Folder' : _fmtSize(entry['size']),
                  style: TextStyle(
                    color: cs.onSurface.withValues(alpha: 0.65),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDirectoryContent(
    AsyncSnapshot<List<Map<String, dynamic>>> snapshot,
    ColorScheme cs,
    ThemeData theme,
  ) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return _buildDirectorySkeleton(cs);
    }

    if (snapshot.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 32, color: cs.error),
              const SizedBox(height: 10),
              Text(
                'Unable to load this folder',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${snapshot.error}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.62),
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => setState(_invalidateCurrentPathCache),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final entries = snapshot.data ?? [];
    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_open_rounded,
              size: 34,
              color: cs.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 10),
            Text(
              'This folder is empty',
              style: theme.textTheme.titleSmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.7),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    final sorted = _sortedEntries(entries);

    switch (_viewType) {
      case SnapshotBrowserViewType.list:
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          itemCount: sorted.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) =>
              _buildListTile(sorted[index], cs, compact: false),
        );
      case SnapshotBrowserViewType.compact:
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          itemCount: sorted.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (context, index) =>
              _buildListTile(sorted[index], cs, compact: true),
        );
      case SnapshotBrowserViewType.grid:
        return LayoutBuilder(
          builder: (context, constraints) {
            final crossAxisCount = constraints.maxWidth >= 1100
                ? 5
                : constraints.maxWidth >= 820
                ? 4
                : constraints.maxWidth >= 560
                ? 3
                : 2;
            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 1.1,
              ),
              itemCount: sorted.length,
              itemBuilder: (context, index) =>
                  _buildGridTile(sorted[index], cs),
            );
          },
        );
    }
  }

  Widget _buildDirectorySkeleton(ColorScheme cs) {
    switch (_viewType) {
      case SnapshotBrowserViewType.list:
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          itemCount: 8,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, _) => const _DirectoryListSkeleton(compact: false),
        );
      case SnapshotBrowserViewType.compact:
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          itemCount: 10,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, _) => const _DirectoryListSkeleton(compact: true),
        );
      case SnapshotBrowserViewType.grid:
        return LayoutBuilder(
          builder: (context, constraints) {
            final crossAxisCount = constraints.maxWidth >= 1100
                ? 5
                : constraints.maxWidth >= 820
                ? 4
                : constraints.maxWidth >= 560
                ? 3
                : 2;
            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 1.1,
              ),
              itemCount: crossAxisCount * 2,
              itemBuilder: (_, _) => const _DirectoryGridSkeleton(),
            );
          },
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final currentKey = _cacheKey(_currentPath);
    final cachedEntries = _resolvedEntries[currentKey];
    return PopScope(
      canPop: _pathStack.length <= 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onPop();
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        appBar: AppBar(
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          titleSpacing: 8,
          title: Row(
            children: [
              Expanded(
                child: Text(
                  'Snapshot ${widget.snapshotLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              _buildViewSwitcher(cs),
            ],
          ),
          leading: _pathStack.length > 1
              ? IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: _onPop,
                )
              : null,
        ),
        body: cachedEntries != null
            ? Column(
                children: [
                  _buildPathRow(cs, theme),
                  Expanded(
                    child: _buildResolvedDirectoryContent(
                      cachedEntries,
                      cs,
                      theme,
                    ),
                  ),
                ],
              )
            : FutureBuilder<List<Map<String, dynamic>>>(
                future: _listDir(_currentPath),
                builder: (context, snapshot) {
                  return Column(
                    children: [
                      _buildPathRow(cs, theme),
                      Expanded(
                        child: _buildDirectoryContent(snapshot, cs, theme),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

extension on _SnapshotBrowserScreenState {
  Widget _buildResolvedDirectoryContent(
    List<Map<String, dynamic>> entries,
    ColorScheme cs,
    ThemeData theme,
  ) {
    return _buildDirectoryContent(
      AsyncSnapshot.withData(ConnectionState.done, entries),
      cs,
      theme,
    );
  }
}

class _TileSkeletonLines extends StatelessWidget {
  final bool compact;

  const _TileSkeletonLines({required this.compact});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: compact ? 52 : 72,
          height: 10,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        SizedBox(height: compact ? 4 : 6),
        Container(
          width: compact ? 34 : 48,
          height: 8,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(999),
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
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
    );
  }
}

class _DirectoryListSkeleton extends StatelessWidget {
  final bool compact;

  const _DirectoryListSkeleton({required this.compact});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 8 : 12,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: compact ? 34 : 40,
            height: compact ? 34 : 40,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: compact ? 120 : 160,
                  height: 12,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                SizedBox(height: compact ? 6 : 8),
                const _TileSkeletonLines(compact: true),
              ],
            ),
          ),
          const SizedBox(width: 12),
          const _TileTrailingSkeleton(),
        ],
      ),
    );
  }
}

class _DirectoryGridSkeleton extends StatelessWidget {
  const _DirectoryGridSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          const Spacer(),
          Container(
            width: 110,
            height: 13,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          const SizedBox(height: 8),
          const _TileSkeletonLines(compact: false),
        ],
      ),
    );
  }
}

class _ViewToggleButton extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ViewToggleButton({
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: selected
              ? cs.primary.withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Icon(
          icon,
          size: 18,
          color: selected ? cs.primary : cs.onSurface.withValues(alpha: 0.62),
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
    final cs = Theme.of(context).colorScheme;
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: onTap == null
            ? cs.onSurface.withValues(alpha: 0.74)
            : cs.primary,
        fontWeight: onTap == null ? FontWeight.w600 : FontWeight.w500,
      ),
    );

    if (onTap == null) return text;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: text,
      ),
    );
  }
}
