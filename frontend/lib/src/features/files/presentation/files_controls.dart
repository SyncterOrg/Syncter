import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/user_home.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/files_place_roots.dart';
import '../application/files_view_options.dart';
import '../domain/file_view.dart';
import '../domain/folder_path.dart';
import '../domain/typed_path.dart';

/// The "Filter this folder…" field above a folder's entries.
class FolderFilterField extends StatelessWidget {
  const FolderFilterField({
    super.key,
    required this.controller,
    required this.onChanged,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: filesFilterFieldKey,
      controller: controller,
      onChanged: onChanged,
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Filter this folder…',
        prefixIcon: const Padding(
          padding: EdgeInsets.all(12),
          child: QuietIcon('search', size: 16),
        ),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear filter',
                icon: const QuietIcon('x', size: 14),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

/// Key of the filter field (tests).
const filesFilterFieldKey = ValueKey<String>('files.filter-field');

/// Key of the path field while it is being typed in (tests).
const filesPathFieldKey = ValueKey<String>('files.path-field');

/// Breadcrumb that turns into a typed path on tap (desktop). Enter opens the
/// typed folder inside the same place; Escape or a tap away cancels.
class FilesPathField extends ConsumerStatefulWidget {
  const FilesPathField({
    super.key,
    required this.path,
    required this.onOpen,
    required this.onCrumb,
  });

  final FolderPath path;
  final ValueChanged<FolderPath> onOpen;
  final ValueChanged<int> onCrumb;

  @override
  ConsumerState<FilesPathField> createState() => _FilesPathFieldState();
}

class _FilesPathFieldState extends ConsumerState<FilesPathField> {
  final _text = TextEditingController();
  bool _editing = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _start() {
    if (widget.path.isThisDeviceRoot) return;
    _text.text = typedPathText(widget.path);
    setState(() => _editing = true);
  }

  void _cancel() {
    if (_editing) setState(() => _editing = false);
  }

  /// Relative text stays in the place; an absolute path or `~/` opens the
  /// local place that holds it (see [typedPathTo]).
  Future<void> _submit(String text) async {
    setState(() => _editing = false);
    var roots = const <LocalPlaceRoot>[];
    try {
      roots = await ref.read(localPlaceRootsProvider.future);
    } catch (error) {
      debugPrint('[FilesPathField] roots failed: ${error.runtimeType}');
    }
    if (!mounted) return;
    final target = typedPathTo(
      widget.path,
      text,
      roots: roots,
      home: userHomeDirectory(),
    );
    if (target != null && target != widget.path) widget.onOpen(target);
  }

  @override
  Widget build(BuildContext context) {
    if (_editing) {
      return CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
        child: TextField(
          key: filesPathFieldKey,
          controller: _text,
          autofocus: true,
          onSubmitted: (text) => unawaited(_submit(text)),
          onTapOutside: (_) => _cancel(),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Type a folder path',
            prefixIcon: const Padding(
              padding: EdgeInsets.all(8),
              child: QuietIcon('folder', size: 14),
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _start,
      child: SizedBox(
        width: double.infinity,
        height: 28,
        child: Align(
          alignment: Alignment.centerLeft,
          child: FilesBreadcrumb(path: widget.path, onTap: widget.onCrumb),
        ),
      ),
    );
  }
}

/// Crumbs from the place down to the open folder. Tapping a crumb opens it.
class FilesBreadcrumb extends StatelessWidget {
  const FilesBreadcrumb({super.key, required this.path, required this.onTap});

  final FolderPath path;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final last = path.crumbs.length - 1;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i <= last; i++) ...[
            InkWell(
              onTap: i == last ? null : () => onTap(i),
              child: Text(
                path.crumbs[i].title,
                style: i == last
                    ? context.toneBody.copyWith(fontWeight: FontWeight.w600)
                    : context.toneCaption,
              ),
            ),
            if (i < last)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: QuietIcon('chevron-right', size: 12),
              ),
          ],
        ],
      ),
    );
  }
}

const _layoutLabels = {
  FilesLayout.mosaic: 'Mosaic',
  FilesLayout.list: 'List',
  FilesLayout.gallery: 'Gallery',
  FilesLayout.columns: 'Columns',
};

const _layoutIcons = {
  FilesLayout.mosaic: 'layout-dashboard',
  FilesLayout.list: 'list',
  FilesLayout.gallery: 'image',
  FilesLayout.columns: 'folders',
};

/// "View & sort": layout, sort and type filter. Columns shows only on desktop.
Future<void> showFilesViewSheet(
  BuildContext context, {
  required bool desktop,
  required String placeId,
}) {
  return showToneSheet<void>(
    context,
    title: 'View & sort',
    builder: (_) => _ViewSheetBody(desktop: desktop, placeId: placeId),
  );
}

class _ViewSheetBody extends ConsumerWidget {
  const _ViewSheetBody({required this.desktop, required this.placeId});

  final bool desktop;
  final String placeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(filesViewOptionsControllerProvider(placeId));
    final notifier = ref.read(
      filesViewOptionsControllerProvider(placeId).notifier,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('View'),
        for (final layout in FilesLayout.values)
          if (desktop || layout != FilesLayout.columns)
            ToneListRow(
              title: _layoutLabels[layout]!,
              leading: ToneRowGlyph(_layoutIcons[layout]!),
              trailingChevron: false,
              trailing: options.layout == layout ? const ToneRowCheck() : null,
              onTap: () => notifier.setLayout(layout),
            ),
        const ToneSectionHeader('Sort'),
        for (final sort in FilesSort.values)
          ToneListRow(
            title: filesSortLabel(sort),
            trailingChevron: false,
            trailing: options.sort == sort ? const ToneRowCheck() : null,
            onTap: () => notifier.setSort(sort),
          ),
        const ToneSectionHeader('Show'),
        for (final type in FilesTypeFilter.values)
          ToneListRow(
            title: filesTypeLabel(type),
            trailingChevron: false,
            trailing: options.type == type ? const ToneRowCheck() : null,
            onTap: () => notifier.setType(type),
          ),
      ],
    );
  }
}
