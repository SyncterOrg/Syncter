import 'package:flutter/material.dart';

import 'clash_prompt.dart';
import 'desktop_files_view.dart';
import 'phone_files_view.dart';

/// Files tab root. Wide windows get the desktop layout; phones get the
/// places list that drills down. Clash prompts for transfers are asked here.
class FilesBrowserScreen extends StatelessWidget {
  const FilesBrowserScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return TransferClashHost(
      child: wide ? const DesktopFilesView() : const PhoneFilesView(),
    );
  }
}
