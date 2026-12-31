import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_folder_tabs.dart';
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
import '../application/files_view_options.dart';
import '../application/files_workspace.dart';
import '../application/folder_entries.dart';
import '../application/place_sections.dart';
import '../application/transfer_queue.dart';
import '../domain/file_view.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart' show FileEntry;
import '../domain/places.dart';
import '../domain/transfer_job.dart';
import '../domain/typed_path.dart' show locationKey;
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
  Navigator.of(context).push(_folderPage(path));
}

const _folderPageName = 'phone-folder';

Route<void> _folderPage(FolderPath path) => MaterialPageRoute<void>(
  settings: const RouteSettings(name: _folderPageName),
  builder: (_) => PhoneFolderScreen(path: path),
);

/// Phone folder page: back arrow, title, "place · parent" subtitle, rows.
/// New folder sits in the header where the place takes new items.
///
/// A window that gets wide, as a phone that unfolds, shows the folder in the
/// desktop layout below.
class PhoneFolderScreen extends ConsumerStatefulWidget {
  const PhoneFolderScreen({super.key, required this.path});

  final FolderPath path;

  @override
  ConsumerState<PhoneFolderScreen> createState() => _PhoneFolderScreenState();
}

class _PhoneFolderScreenState extends ConsumerState<PhoneFolderScreen> {
  /// The open folder. A tab changes it in place, so Back still goes up.
  late FolderPath _path = widget.path;
  final _sorted = VisibleEntriesCache();
  bool? _wide;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wide = MediaQuery.sizeOf(context).width >= 760;
    if (_wide == false && wide) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _leaveToDesktop());
    }
    _wide = wide;
  }

  void _leaveToDesktop() {
    if (!mounted || !_wide! || !(ModalRoute.isCurrentOf(context) ?? false)) {
      return;
    }
    final files = ref.read(filesWorkspaceControllerProvider);
    final open = files.activeTab.pane.current.locationId;
    if (locationKey(open) != locationKey(_path.locationId)) {
      ref.read(filesWorkspaceControllerProvider.notifier).open(_path);
    }
    Navigator.of(context)
        .popUntil((route) => route.settings.name != _folderPageName);
  }

  /// Columns on a phone: this folder and the ones beside it. Null in another
  /// view, for a place itself, and while there is nothing to choose from.
  ({FolderPath parent, List<FileEntry> folders, int open})? _beside() {
    final depth = _path.crumbs.length;
    final options = ref.watch(
      filesViewOptionsControllerProvider(_path.place.id),
    );
    if (options.layout != FilesLayout.columns || depth < 2) return null;
    final parent = _path.upTo(depth - 2);
    if (parent.isThisDeviceRoot) return null;
    final items = ref.watch(folderEntriesProvider(parent.locationId)).value;
    if (items == null) return null;
    final folders = [
      for (final entry in _sorted.of(
        items.items,
        sort: options.sort,
        type: FilesTypeFilter.all,
      ))
        if (entry.isFolder) entry,
    ];
    final id = locationKey(_path.locationId);
    final open = folders.indexWhere((entry) => locationKey(entry.id) == id);
    if (open < 0 || folders.length < 2) return null;
    return (parent: parent, folders: folders, open: open);
  }

  void _openBeside(FolderPath parent, FileEntry folder) {
    final next = parent.child(FolderRef(id: folder.id, title: folder.name));
    unawaited(ref.read(filesPreferencesProvider.notifier).recordRecent(next));
    setState(() => _path = next);
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    final beside = _beside();
    final siblings = beside == null
        ? null
        : SiblingFolders(
            parent: beside.parent.locationId,
            names: [for (final folder in beside.folders) folder.name],
            open: beside.open,
          );
    void openBeside(int index) =>
        _openBeside(beside!.parent, beside.folders[index]);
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: TonePushedHeader(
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
                      onPressed: () =>
                          showFilesViewSheet(context, placeId: path.place.id),
                    ),
                  ],
                ),
              ),
            ),
            if (siblings != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ToneFolderTabs(
                  siblings: siblings,
                  onSelect: openBeside,
                  gutter: 16,
                ),
              ),
            Expanded(
              child: ToneFolderSwipe(
                folder: path.locationId,
                siblings: siblings,
                onSelect: openBeside,
                child: FolderEntriesView(
                  path: path,
                  desktop: false,
                  onOpenFolder: (child) =>
                      openFolderOnPhone(context, ref, child),
                  onReplaceFolder: (other) =>
                      Navigator.of(context).pushReplacement(_folderPage(other)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
