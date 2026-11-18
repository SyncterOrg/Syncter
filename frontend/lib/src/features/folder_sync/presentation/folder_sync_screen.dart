import 'package:flutter/material.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
import 'folder_sync_section.dart';

class FolderSyncScreen extends StatelessWidget {
  const FolderSyncScreen({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Folder sync',
            subtitle: repository.name,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 36),
          FolderSyncSection(repository: repository),
          const SizedBox(height: 40),
        ],
      ),
    );
  }
}
