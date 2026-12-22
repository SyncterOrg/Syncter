import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_icons.dart';
import '../application/thumbnail_queue.dart';
import '../domain/file_actions.dart';
import '../domain/location_models.dart';
import 'files_image.dart';

/// The picture of a tile: an image thumbnail once it is fetched, otherwise the
/// icon for the entry. Fetching starts when the tile builds and stops when it
/// leaves the grid.
class FileThumbnail extends ConsumerStatefulWidget {
  const FileThumbnail({super.key, required this.entry, required this.iconSize});

  final FileEntry entry;
  final double iconSize;

  @override
  ConsumerState<FileThumbnail> createState() => _FileThumbnailState();
}

class _FileThumbnailState extends ConsumerState<FileThumbnail> {
  final String _token = newThumbnailToken();
  late final ThumbnailQueue _queue;
  String? _path;

  @override
  void initState() {
    super.initState();
    // Read here, not in dispose: the queue is needed to cancel the request.
    _queue = ref.read(thumbnailQueueProvider);
    if (kIsWeb || widget.entry.isFolder || !hasThumbnail(widget.entry.name)) {
      return;
    }
    _queue.request(widget.entry, token: _token).then((path) {
      if (mounted && path != null) setState(() => _path = path);
    });
  }

  @override
  void dispose() {
    _queue.cancel(_token);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    if (path == null) {
      return Center(
        child: QuietIcon(
          widget.entry.isFolder ? 'folder' : 'file',
          size: widget.iconSize,
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: filePicture(widget.entry.name, path, maxDimension: 512),
    );
  }
}
