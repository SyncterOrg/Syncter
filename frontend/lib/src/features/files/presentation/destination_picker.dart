import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/folder_entries.dart';
import '../application/place_sections.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import '../domain/places.dart';
import 'files_batch.dart';
import 'files_errors.dart';
import 'files_rows_sliver.dart';

/// Asks where to copy or move [entry], then starts the job. The job runs in
/// the background; a name clash comes back as a prompt.
Future<void> transferFlow(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
  required bool move,
  required String sourcePlaceTitle,
}) async {
  final destination = await pickDestinationFolder(
    context,
    title: move ? 'Move to' : 'Copy to',
  );
  if (destination == null || !context.mounted) return;
  await startTransfers(
    context,
    ref,
    entries: entries,
    dest: destination,
    move: move,
    fromPlace: sourcePlaceTitle,
  );
}

/// Asks for a folder to copy, move or restore into. Null when the person
/// closes the sheet.
Future<FolderPath?> pickDestinationFolder(
  BuildContext context, {
  required String title,
}) {
  return showToneSheet<FolderPath>(
    context,
    title: title,
    builder: (_) => const _DestinationBody(),
  );
}

/// Places, then folders inside them. Returns the folder chosen with the
/// confirm button.
class _DestinationBody extends ConsumerStatefulWidget {
  const _DestinationBody();

  @override
  ConsumerState<_DestinationBody> createState() => _DestinationBodyState();
}

class _DestinationBodyState extends ConsumerState<_DestinationBody> {
  FolderPath? _at;

  @override
  Widget build(BuildContext context) {
    final at = _at;
    final body = at == null ? _places() : _folders(at);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (at != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  icon: QuietIcon('arrow-left', size: 18),
                  onPressed: () => setState(() {
                    _at = at.crumbs.length > 1
                        ? at.upTo(at.crumbs.length - 2)
                        : null;
                  }),
                ),
                Expanded(
                  child: Text(
                    at.current.title,
                    style: context.toneBody,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: body,
        ),
        if (at != null) ...[
          const SizedBox(height: 16),
          ToneButton(
            label: 'Choose this folder',
            expand: true,
            onPressed: () => Navigator.of(context).pop(at),
          ),
        ],
      ],
    );
  }

  Widget _places() {
    final sections = ref.watch(placeSectionsProvider);
    return sections.when(
      loading: () => const Center(child: ToneLoader()),
      error: (_, _) => const SizedBox.shrink(),
      data: (sections) {
        final places = [
          for (final section in sections)
            if (section.group == PlaceGroup.thisDevice ||
                section.group == PlaceGroup.connections)
              for (final item in section.items)
                if (item.target case FolderTarget(:final path))
                  (
                    title: item.title,
                    path: path,
                    icon: section.group == PlaceGroup.connections
                        ? 'cloud'
                        : 'folder',
                  ),
        ];
        return ListView(
          shrinkWrap: true,
          children: [
            ToneGroupCard(
              children: [
                for (final place in places)
                  ToneListRow(
                    title: place.title,
                    leading: ToneRowGlyph(place.icon),
                    onTap: () => setState(() => _at = place.path),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _folders(FolderPath at) {
    final listing = ref.watch(folderEntriesProvider(at.locationId));
    return listing.when(
      loading: () => const Center(child: ToneLoader()),
      error: (error, _) =>
          Text(filesErrorMessage(error), style: context.toneCaption),
      data: (data) {
        final folders = [
          for (final entry in data.items)
            if (entry.isFolder) entry,
        ];
        if (folders.isEmpty && !data.done) {
          return const Center(child: ToneLoader());
        }
        if (folders.isEmpty) {
          return Text('No folders here.', style: context.toneCaption);
        }
        return ToneListFade(
          child: CustomScrollView(
            shrinkWrap: true,
            slivers: [
              FilesRowsSliver(
                itemCount: folders.length,
                itemBuilder: (context, index) => ToneListRow(
                  title: folders[index].name,
                  leading: const ToneRowGlyph('folder'),
                  onTap: () => setState(
                    () => _at = at.child(
                      FolderRef(
                        id: folders[index].id,
                        title: folders[index].name,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
