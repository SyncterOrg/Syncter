import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_file/open_file.dart';

import '../../../core/ffi/repository.dart';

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

class _SnapshotBrowserScreenState
    extends ConsumerState<SnapshotBrowserScreen> {
  // Stack of directory paths; '/' is the root.
  final List<String> _pathStack = ['/'];

  // Cache: path → entries (avoids re-fetching on back navigation)
  final Map<String, Future<List<Map<String, dynamic>>>> _cache = {};

  String get _currentPath => _pathStack.last;

  // Tracks which file is being extracted so we can show a per-tile spinner.
  final Set<String> _extracting = {};

  Future<List<Map<String, dynamic>>> _listDir(String path) {
    return _cache.putIfAbsent(
      path,
      () => ref
          .read(ffiRepositoryProvider)
          .listDir(widget.snapshotID, path, widget.password)
          .then((entries) {
        // Pre-warm immediate children so tapping a sub-dir is instant.
        _prefetchChildDirs(path, entries);
        return entries;
      }),
    );
  }

  /// Kicks off background fetches for all sub-directories in [entries] so
  /// they are cached before the user taps into them.
  void _prefetchChildDirs(
      String parentPath, List<Map<String, dynamic>> entries) {
    for (final entry in entries) {
      if ((entry['type'] as String? ?? '') != 'dir') continue;
      final name = entry['name'] as String? ?? '';
      if (name.isEmpty) continue;
      final childPath =
          parentPath == '/' ? '/$name' : '$parentPath/$name';
      _cache.putIfAbsent(
        childPath,
        () => ref.read(ffiRepositoryProvider).listDir(
              widget.snapshotID, childPath, widget.password),
      );
    }
  }

  void _pushDir(String name) {
    final next = _currentPath == '/'
        ? '/$name'
        : '$_currentPath/$name';
    setState(() => _pathStack.add(next));
  }

  bool _onPop() {
    if (_pathStack.length > 1) {
      setState(() => _pathStack.removeLast());
      return false; // handled
    }
    return true; // allow route pop
  }

  Future<void> _openFile(String name, String fullPath) async {
    setState(() => _extracting.add(fullPath));
    try {
      final localPath = await ref
          .read(ffiRepositoryProvider)
          .extractFile(widget.snapshotID, fullPath, widget.password);

      if (!mounted) return;

      final ext = name.contains('.')
          ? name.split('.').last.toLowerCase()
          : '';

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
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to extract file: $e')),
      );
    } finally {
      if (mounted) setState(() => _extracting.remove(fullPath));
    }
  }

  bool _isImage(String ext) =>
      const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'svg'}
          .contains(ext);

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
              title: Text(name,
                  style: const TextStyle(fontSize: 14),
                  overflow: TextOverflow.ellipsis),
              backgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            Flexible(
              child: InteractiveViewer(
                child: Image.file(
                  File(localPath),
                  fit: BoxFit.contain,
                  errorBuilder: (_, e, __) => Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Could not render image: $e',
                        style: const TextStyle(color: Colors.white)),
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

  // ──────────────────────────────────────────────────────────────────────────
  // Helpers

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
    if (const {'txt', 'md', 'log', 'csv', 'json', 'yaml', 'yml', 'xml',
        'toml', 'ini', 'conf'}.contains(ext)) {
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

  // ──────────────────────────────────────────────────────────────────────────
  // Build

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    final crumbs = _buildBreadcrumbs();

    return PopScope(
      canPop: _pathStack.length <= 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onPop();
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Snapshot ${widget.snapshotLabel}',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              if (crumbs.isNotEmpty)
                Text(
                  crumbs,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: cs.onSurface.withValues(alpha: 0.6)),
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
          leading: _pathStack.length > 1
              ? IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => _onPop(),
                )
              : null,
        ),
        body: FutureBuilder<List<Map<String, dynamic>>>(
          future: _listDir(_currentPath),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline_rounded,
                          size: 48, color: cs.error),
                      const SizedBox(height: 12),
                      Text(
                        'Failed to list directory',
                        style: theme.textTheme.titleMedium
                            ?.copyWith(color: cs.error),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${snapshot.error}',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurface.withValues(alpha: 0.6)),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () {
                          // Clear cache entry and rebuild
                          setState(() => _cache.remove(_currentPath));
                        },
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
                    Icon(Icons.folder_open_rounded,
                        size: 48, color: cs.onSurface.withValues(alpha: 0.3)),
                    const SizedBox(height: 12),
                    Text('Empty directory',
                        style: theme.textTheme.titleMedium?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.55))),
                  ],
                ),
              );
            }

            // Sort: directories first, then files alphabetically.
            final sorted = List<Map<String, dynamic>>.from(entries)
              ..sort((a, b) {
                final aDir = (a['type'] as String? ?? '') == 'dir';
                final bDir = (b['type'] as String? ?? '') == 'dir';
                if (aDir != bDir) return aDir ? -1 : 1;
                return ((a['name'] as String?) ?? '')
                    .compareTo((b['name'] as String?) ?? '');
              });

            return ListView.builder(
              itemCount: sorted.length,
              itemBuilder: (context, index) {
                final entry = sorted[index];
                final name = entry['name'] as String? ?? '';
                final type = entry['type'] as String? ?? 'file';
                final isDir = type == 'dir';
                final fullPath = _currentPath == '/'
                    ? '/$name'
                    : '$_currentPath/$name';
                final isExtracting = _extracting.contains(fullPath);

                return ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _colorFor(entry, cs).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: isExtracting
                        ? Padding(
                            padding: const EdgeInsets.all(10),
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: _colorFor(entry, cs)),
                          )
                        : Icon(_iconFor(entry),
                            color: _colorFor(entry, cs), size: 22),
                  ),
                  title: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: isDir
                            ? FontWeight.w500
                            : FontWeight.normal,
                        color: cs.onSurface),
                  ),
                  subtitle: isDir
                      ? null
                      : Text(
                          _fmtSize(entry['size']),
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurface.withValues(alpha: 0.55)),
                        ),
                  trailing: isDir
                      ? Icon(Icons.chevron_right_rounded,
                          color: cs.onSurface.withValues(alpha: 0.35))
                      : null,
                  onTap: isExtracting
                      ? null
                      : () {
                          if (isDir) {
                            _pushDir(name);
                          } else {
                            _openFile(name, fullPath);
                          }
                        },
                );
              },
            );
          },
        ),
      ),
    );
  }

  String _buildBreadcrumbs() {
    if (_currentPath == '/') return '/';
    return _currentPath;
  }
}
