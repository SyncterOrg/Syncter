import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/presentation/connect_screen.dart';
import '../application/files_preferences.dart';
import '../application/files_providers.dart';
import '../application/phone_open_folders.dart';
import '../application/place_sections.dart';
import '../application/transfer_queue.dart';
import '../domain/folder_path.dart';
import '../domain/places.dart';
import '../domain/transfer_job.dart';
import 'files_access_notice.dart';
import 'files_action_sheets.dart';
import 'files_controls.dart';
import 'files_format.dart';
import 'files_file_actions.dart';
import 'files_widgets.dart';
import 'folder_entries_view.dart';
import 'transfers_view.dart';

/// Phone Files: the places list. Each place drills down into its folders.
class PhoneFilesView extends ConsumerWidget {
  const PhoneFilesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = ref.watch(placeSectionsProvider);
    final jobs = ref.watch(transferQueueProvider).value ?? const [];
    return Material(
      color: context.quietCanvas,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Files', style: context.toneTabTitle),
            ),
            Expanded(
              child: sections.when(
                loading: () => const Center(child: ToneLoader()),
                error: (error, _) => FilesMessage(
                  subject: ToneIllustrationSubject.error,
                  title: "Couldn't load your places",
                  body: uiErrorMessage(error),
                ),
                data: (sections) {
                  final thisDevice = _itemsOf(sections, PlaceGroup.thisDevice);
                  final connections = _itemsOf(
                    sections,
                    PlaceGroup.connections,
                  );
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 104),
                    children: [
                      if (thisDevice.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const FilesAccessNotice(),
                      ],
                      for (final section in sections)
                        if (section.group != PlaceGroup.thisDevice &&
                            section.group != PlaceGroup.connections) ...[
                          ToneSectionHeader(placeGroupLabel(section.group)),
                          ToneGroupCard(
                            children: [
                              for (final item in section.items)
                                PlaceRow(
                                  item: item,
                                  group: section.group,
                                  onOpenFolder: (path) =>
                                      openFolderOnPhone(context, ref, path),
                                ),
                            ],
                          ),
                        ],
                      ToneSectionHeader(placeGroupLabel(PlaceGroup.thisDevice)),
                      ToneGroupCard(
                        children: [
                          for (final item in thisDevice)
                            PlaceRow(
                              item: item,
                              group: PlaceGroup.thisDevice,
                              onOpenFolder: (path) =>
                                  openFolderOnPhone(context, ref, path),
                            ),
                          if (thisDevice.isEmpty)
                            ToneListRow(
                              title: 'Add a folder',
                              leading: const ToneRowGlyph('folder-plus'),
                              onTap: () => addFolderOnDevice(context, ref),
                            ),
                        ],
                      ),
                      ToneSectionHeader(
                        placeGroupLabel(PlaceGroup.connections),
                      ),
                      ToneGroupCard(
                        children: [
                          for (final item in connections)
                            PlaceRow(
                              item: item,
                              group: PlaceGroup.connections,
                              onOpenFolder: (path) =>
                                  openFolderOnPhone(context, ref, path),
                            ),
                          if (connections.isEmpty)
                            ToneListRow(
                              title: 'Add a connection',
                              leading: const ToneRowGlyph('cloud'),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const ConnectScreen(),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ToneGroupCard(
                        children: [
                          ToneListRow(
                            title: 'Transfers',
                            subtitle: TransferCounts.of(jobs).placeLine,
                            leading: const ToneRowGlyph('list-ordered'),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const TransfersScreen(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<PlaceItem> _itemsOf(List<PlaceSection> sections, PlaceGroup group) => [
  for (final section in sections)
    if (section.group == group) ...section.items,
];

/// Pushes a folder page and records it under Recent.
void openFolderOnPhone(BuildContext context, WidgetRef ref, FolderPath path) {
  unawaited(ref.read(filesPreferencesProvider.notifier).recordRecent(path));
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => PhoneFolderScreen(path: path)),
  );
}

/// Phone folder page: back arrow, title, "place · parent" subtitle, rows.
/// New folder sits in the header where the place takes new items.
class PhoneFolderScreen extends StatelessWidget {
  const PhoneFolderScreen({super.key, required this.path});

  final FolderPath path;

  @override
  Widget build(BuildContext context) => _OpenFolderMark(
    path: path,
    child: _PhoneFolderPage(path: path),
  );
}

/// Tells the transfer queue this folder page is open while it is mounted.
class _OpenFolderMark extends ConsumerStatefulWidget {
  const _OpenFolderMark({required this.path, required this.child});

  final FolderPath path;
  final Widget child;

  @override
  ConsumerState<_OpenFolderMark> createState() => _OpenFolderMarkState();
}

class _OpenFolderMarkState extends ConsumerState<_OpenFolderMark> {
  // Cached here: ref must not be read in dispose.
  late final PhoneOpenFolders _openFolders;

  @override
  void initState() {
    super.initState();
    _openFolders = ref.read(phoneOpenFoldersProvider.notifier);
    // Riverpod rejects provider writes during build, and initState and
    // dispose run inside it, so the write waits for the microtask queue.
    final path = widget.path;
    unawaited(Future.microtask(() => _openFolders.open(path)));
  }

  @override
  void dispose() {
    final path = widget.path;
    unawaited(Future.microtask(() => _openFolders.close(path)));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _PhoneFolderPage extends ConsumerWidget {
  const _PhoneFolderPage({required this.path});

  final FolderPath path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canCreate =
        !path.isThisDeviceRoot &&
        (ref
                .watch(folderLocationProvider(path.locationId))
                .value
                ?.capabilities
                .write ??
            false);
    return Scaffold(
      backgroundColor: context.quietCanvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TonePushedHeader(
              title: path.current.title,
              subtitle: folderSubtitle([
                for (final crumb in path.crumbs) crumb.title,
              ]),
              onBack: () => Navigator.of(context).maybePop(),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (canCreate && !kIsWeb) ...[
                    ToneIconButton(
                      icon: 'hard-drive-upload',
                      tooltip: 'Upload',
                      onPressed: () => uploadFlow(context, ref, dest: path),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (canCreate) ...[
                    ToneIconButton(
                      icon: 'folder-plus',
                      tooltip: 'New folder',
                      onPressed: () => newFolderFlow(
                        context,
                        ref,
                        parentId: path.locationId,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  ToneIconButton(
                    icon: 'sliders-horizontal',
                    tooltip: 'View, sort and filter',
                    onPressed: () => showFilesViewSheet(
                      context,
                      desktop: false,
                      placeId: path.place.id,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FolderEntriesView(
                path: path,
                desktop: false,
                onOpenFolder: (child) => openFolderOnPhone(context, ref, child),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
