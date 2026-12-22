import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../permissions/application/storage_access_controller.dart';

/// Amber notice shown where a local folder is browsed or added without
/// Android file access is missing. Empty everywhere else.
class FilesAccessNotice extends ConsumerWidget {
  const FilesAccessNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(storageAccessControllerProvider).value;
    if (status == null || !status.isNeedsAccess) {
      return const SizedBox.shrink();
    }
    final copy = allowFilesCopy();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: ToneBanner(
        role: ToneRole.amber,
        icon: 'folder-cog',
        title: copy.title!,
        body: copy.message,
        actionLabel: copy.actionLabel,
        onAction: () =>
            ref.read(storageAccessControllerProvider.notifier).requestAccess(),
      ),
    );
  }
}
