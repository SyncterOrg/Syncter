import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/files_workspace.dart';
import '../domain/folder_path.dart';
import 'clash_prompt.dart';
import 'desktop_files_view.dart';
import 'phone_files_view.dart';

/// Files tab root. Wide windows get the desktop layout; phones get the
/// places list that drills down. Clash prompts for transfers are asked here.
///
/// A window that gets narrower, as a phone that folds, keeps its open folder.
class FilesBrowserScreen extends ConsumerStatefulWidget {
  const FilesBrowserScreen({super.key});

  @override
  ConsumerState<FilesBrowserScreen> createState() => _FilesBrowserScreenState();
}

class _FilesBrowserScreenState extends ConsumerState<FilesBrowserScreen> {
  bool? _wide;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wide = MediaQuery.sizeOf(context).width >= 760;
    if (_wide == true && !wide) {
      // Read now: the tabs go away with the wide layout.
      final open = ref.read(filesWorkspaceControllerProvider).activeTab.pane;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _keepFolder(open.current),
      );
    }
    _wide = wide;
  }

  void _keepFolder(FolderPath open) {
    if (!mounted || _wide! || open.isThisDeviceRoot) return;
    if (ModalRoute.isCurrentOf(context) ?? false) {
      openFolderOnPhone(context, ref, open);
    }
  }

  @override
  Widget build(BuildContext context) {
    return TransferClashHost(
      child: _wide! ? const DesktopFilesView() : const PhoneFilesView(),
    );
  }
}
