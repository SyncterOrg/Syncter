import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart'
    show kBackMouseButton, kForwardMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/files_preferences.dart';
import '../application/files_providers.dart';
import '../application/files_workspace.dart';
import '../application/folder_entries.dart';
import '../application/place_sections.dart';
import '../application/transfer_queue.dart';
import '../domain/dragged_entry.dart';
import '../domain/files_saved_state.dart';
import '../domain/folder_path.dart';
import '../domain/places.dart';
import '../domain/transfer_job.dart';
import '../domain/file_view.dart';
import 'files_action_sheets.dart';
import 'files_controls.dart';
import 'files_drag.dart';
import 'files_file_actions.dart';
import 'files_widgets.dart';
import 'folder_entries_view.dart';
import 'transfers_view.dart';

/// Desktop Files: places sidebar, tabs, back and forward, and a folder with
/// its breadcrumb. Two panes side by side when the split view is on.
class DesktopFilesView extends ConsumerStatefulWidget {
  const DesktopFilesView({super.key});

  @override
  ConsumerState<DesktopFilesView> createState() => _DesktopFilesViewState();
}

class _DesktopFilesViewState extends ConsumerState<DesktopFilesView> {
  bool _restored = false;
  bool _showTransfers = false;
  ProviderSubscription<AsyncValue<FilesSavedState>>? _restoreSubscription;

  @override
  void initState() {
    super.initState();
    // Restores the last tabs once, when the saved state loads. The workspace
    // starts with them when it has loaded before.
    _restored = ref.read(filesPreferencesProvider).hasValue;
    _restoreSubscription = ref.listenManual<AsyncValue<FilesSavedState>>(
      filesPreferencesProvider,
      (_, next) {
        if (_restored || !next.hasValue) return;
        _restored = true;
        ref
            .read(filesWorkspaceControllerProvider.notifier)
            .restore(next.requireValue.workspace);
      },
    );
  }

  @override
  void dispose() {
    _restoreSubscription?.close();
    super.dispose();
  }

  void _openFolder(FolderPath path) {
    if (_showTransfers) setState(() => _showTransfers = false);
    ref.read(filesWorkspaceControllerProvider.notifier).open(path);
  }

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(filesWorkspaceControllerProvider);
    final controller = ref.read(filesWorkspaceControllerProvider.notifier);
    final tab = workspace.activeTab;
    final sections = ref.watch(placeSectionsProvider).value ?? const [];
    final transferJobs = ref.watch(transferQueueProvider).value ?? const [];
    final currentFolder = tab.pane.current;

    return Listener(
      onPointerDown: (event) {
        if (event.buttons & kBackMouseButton != 0) controller.back();
        if (event.buttons & kForwardMouseButton != 0) controller.forward();
      },
      child: CallbackShortcuts(
        bindings: _shortcuts(controller, workspace),
        child: Focus(
          autofocus: true,
          child: Material(
            color: context.quietCanvas,
            child: SafeArea(
              left: false,
              bottom: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 232,
                    child: _PlacesSidebar(
                      sections: sections,
                      focused: currentFolder,
                      onOpenFolder: _openFolder,
                      onAddFolder: () => addFolderOnDevice(context, ref),
                      transfersActive: _showTransfers,
                      transferLine: TransferCounts.of(transferJobs).placeLine,
                      onTransfers: () => setState(() => _showTransfers = true),
                    ),
                  ),
                  VerticalDivider(width: 1, color: context.quietHair),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!_showTransfers && workspace.tabs.length > 1)
                          _TabStrip(
                            workspace: workspace,
                            controller: controller,
                            onDropOn: (index, drag) => dropEntry(
                              context,
                              ref,
                              drag,
                              workspace.tabs[index].pane.current,
                              dropEffectFor(
                                drag,
                                workspace.tabs[index].pane.current,
                              ),
                            ),
                          ),
                        if (!_showTransfers)
                          _Toolbar(
                            canBack: tab.pane.canGoBack,
                            canForward: tab.pane.canGoForward,
                            split: tab.split,
                            folder: currentFolder,
                            onBack: controller.back,
                            onForward: controller.forward,
                            onRefresh: () => _refresh(currentFolder),
                            onToggleSplit: controller.toggleSplit,
                            onView: () => showFilesViewSheet(
                              context,
                              placeId: currentFolder.place.id,
                            ),
                          ),
                        Expanded(
                          child: _showTransfers
                              ? const TransfersView(desktop: true)
                              : tab.split
                              ? Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: _pane(tab, 0, controller)),
                                    VerticalDivider(
                                      width: 1,
                                      color: context.quietHair,
                                    ),
                                    Expanded(child: _pane(tab, 1, controller)),
                                  ],
                                )
                              : _pane(tab, 0, controller),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pane(FilesTab tab, int index, FilesWorkspaceController controller) {
    final pane = tab.panes[index];
    return _DesktopPane(
      key: ValueKey('pane-$index'),
      pane: pane,
      focused: tab.focused == index,
      marked: tab.split,
      onFocus: () => controller.focusPane(index),
      onOpen: (path) {
        if (tab.focused != index) controller.focusPane(index);
        _openFolder(path);
      },
      onReplace: (path) {
        if (tab.focused != index) controller.focusPane(index);
        controller.replace(path);
      },
      onCrumb: (crumb) {
        if (tab.focused != index) controller.focusPane(index);
        _openFolder(pane.current.upTo(crumb));
      },
      onDropEntry: (drag, effect) =>
          dropEntry(context, ref, drag, pane.current, effect),
    );
  }

  void _refresh(FolderPath path) {
    if (path.isThisDeviceRoot) return;
    ref.read(folderEntriesProvider(path.locationId).notifier).refresh();
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts(
    FilesWorkspaceController controller,
    FilesWorkspace workspace,
  ) {
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    SingleActivator command(LogicalKeyboardKey key) =>
        SingleActivator(key, meta: mac, control: !mac);
    return {
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
          controller.back,
      const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
          controller.forward,
      if (mac)
        const SingleActivator(LogicalKeyboardKey.arrowLeft, meta: true):
            controller.back,
      if (mac)
        const SingleActivator(LogicalKeyboardKey.arrowRight, meta: true):
            controller.forward,
      command(LogicalKeyboardKey.keyT): () =>
          controller.openTab(FolderPath.thisDevice()),
      command(LogicalKeyboardKey.keyW): () =>
          controller.closeTab(workspace.active),
      command(LogicalKeyboardKey.keyR): () =>
          _refresh(workspace.activeTab.pane.current),
    };
  }
}

class _PlacesSidebar extends StatelessWidget {
  const _PlacesSidebar({
    required this.sections,
    required this.focused,
    required this.onOpenFolder,
    required this.onAddFolder,
    required this.transfersActive,
    required this.transferLine,
    required this.onTransfers,
  });

  final List<PlaceSection> sections;
  final FolderPath focused;
  final ValueChanged<FolderPath> onOpenFolder;
  final VoidCallback onAddFolder;
  final bool transfersActive;
  final String transferLine;
  final VoidCallback onTransfers;

  @override
  Widget build(BuildContext context) {
    final thisDeviceIndex = sections.indexWhere(
      (section) => section.group == PlaceGroup.thisDevice,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
      children: [
        for (var i = 0; i < sections.length; i++) ...[
          const SizedBox(height: 12),
          ToneSectionHeader(placeGroupLabel(sections[i].group)),
          for (final item in sections[i].items)
            PlaceRow(
              item: item,
              group: sections[i].group,
              compact: true,
              selected: _isFocused(item),
              onOpenFolder: onOpenFolder,
            ),
          if (i == thisDeviceIndex)
            _SidebarRow(
              icon: 'folder-plus',
              label: 'Add folder',
              onTap: onAddFolder,
            ),
        ],
        if (thisDeviceIndex < 0) ...[
          const SizedBox(height: 12),
          const ToneSectionHeader('This device'),
          _SidebarRow(
            icon: 'folder-plus',
            label: 'Add folder',
            onTap: onAddFolder,
          ),
        ],
        const SizedBox(height: 12),
        _SidebarRow(
          icon: 'list-ordered',
          label: 'Transfers',
          trailing: transferLine,
          selected: transfersActive,
          onTap: onTransfers,
        ),
      ],
    );
  }

  bool _isFocused(PlaceItem item) {
    final target = item.target;
    return target is FolderTarget && target.path.current == focused.current;
  }
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.selected = false,
  });

  final String icon;
  final String label;
  final String? trailing;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? context.mono.soft : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            QuietIcon(icon, size: 16),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: context.toneBody,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailing != null)
              Flexible(
                child: Text(
                  trailing!,
                  style: context.toneCaption,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.workspace,
    required this.controller,
    required this.onDropOn,
  });

  final FilesWorkspace workspace;
  final FilesWorkspaceController controller;

  /// Drop on a tab copies the dragged entry into that tab's folder.
  final void Function(int index, DraggedEntry drag) onDropOn;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (var i = 0; i < workspace.tabs.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: DragTarget<DraggedEntry>(
                onAcceptWithDetails: (details) => onDropOn(i, details.data),
                builder: (context, candidates, _) => InkWell(
                  onTap: () => controller.selectTab(i),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: candidates.isNotEmpty
                          ? context.mono.accentSoft
                          : i == workspace.active
                          ? context.mono.soft
                          : null,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          workspace.tabs[i].panes.first.current.current.title,
                          style: context.toneBody,
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => controller.closeTab(i),
                          child: QuietIcon('x', size: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ToneIconButton(
            icon: 'plus',
            tooltip: 'New tab',
            onPressed: () => controller.openTab(FolderPath.thisDevice()),
          ),
        ],
      ),
    );
  }
}

class _Toolbar extends ConsumerWidget {
  const _Toolbar({
    required this.canBack,
    required this.canForward,
    required this.split,
    required this.folder,
    required this.onBack,
    required this.onForward,
    required this.onRefresh,
    required this.onToggleSplit,
    required this.onView,
  });

  final bool canBack;
  final bool canForward;
  final bool split;
  final FolderPath folder;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onRefresh;
  final VoidCallback onToggleSplit;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // New folder and Upload show only where the place takes new items.
    final canCreate =
        !folder.isThisDeviceRoot &&
        (ref
                .watch(folderLocationProvider(folder.locationId))
                .value
                ?.capabilities
                .write ??
            false);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          ToneIconButton(
            icon: 'arrow-left',
            tooltip: 'Back',
            onPressed: canBack ? onBack : null,
          ),
          const SizedBox(width: 6),
          ToneIconButton(
            icon: 'arrow-right',
            tooltip: 'Forward',
            onPressed: canForward ? onForward : null,
          ),
          const Spacer(),
          if (canCreate && !kIsWeb) ...[
            ToneIconButton(
              icon: 'hard-drive-upload',
              tooltip: 'Upload',
              onPressed: () => uploadFlow(context, ref, dest: folder),
            ),
            const SizedBox(width: 6),
          ],
          if (canCreate) ...[
            ToneIconButton(
              icon: 'folder-plus',
              tooltip: 'New folder',
              onPressed: () =>
                  newFolderFlow(context, ref, parentId: folder.locationId),
            ),
            const SizedBox(width: 6),
          ],
          ToneIconButton(
            icon: 'sliders-horizontal',
            tooltip: 'View, sort and filter',
            onPressed: onView,
          ),
          const SizedBox(width: 6),
          ToneIconButton(
            icon: 'refresh-cw',
            tooltip: 'Refresh',
            onPressed: onRefresh,
          ),
          const SizedBox(width: 6),
          ToneIconButton(
            icon: 'arrow-left-right',
            tooltip: split ? 'Close split view' : 'Split view',
            onPressed: onToggleSplit,
          ),
        ],
      ),
    );
  }
}

class _DesktopPane extends StatelessWidget {
  const _DesktopPane({
    super.key,
    required this.pane,
    required this.focused,
    required this.marked,
    required this.onFocus,
    required this.onOpen,
    required this.onReplace,
    required this.onCrumb,
    required this.onDropEntry,
  });

  final FilesPane pane;
  final bool focused;
  final bool marked;
  final VoidCallback onFocus;
  final ValueChanged<FolderPath> onOpen;
  final ValueChanged<FolderPath> onReplace;
  final ValueChanged<int> onCrumb;
  final void Function(DraggedEntry drag, DropEffect effect) onDropEntry;

  @override
  Widget build(BuildContext context) {
    final path = pane.current;
    return Listener(
      onPointerDown: (_) {
        if (!focused) onFocus();
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: marked && focused
              ? Border.all(color: context.mono.accent)
              : null,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilesPathField(path: path, onOpen: onOpen, onCrumb: onCrumb),
              const SizedBox(height: 10),
              Text(path.current.title, style: context.tonePushedTitle),
              const SizedBox(height: 12),
              Expanded(
                child: FilesDropZone(
                  key: ValueKey(path),
                  dest: path,
                  onDrop: onDropEntry,
                  child: FolderEntriesView(
                    key: ValueKey(path),
                    path: path,
                    desktop: true,
                    onOpenFolder: onOpen,
                    onReplaceFolder: onReplace,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
