import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/folder_sync_conflicts.dart';
import '../application/folder_sync_runner.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_conflict.dart';

/// Conflict card rows with Keep local / Keep remote / Keep both / Dismiss.
/// Shared by the pair page and the Sync conflicts screen.
class FolderSyncConflictRows extends ConsumerWidget {
  const FolderSyncConflictRows({
    super.key,
    required this.pairId,
    required this.conflicts,
  });

  final String pairId;
  final List<SyncConflict> conflicts;

  Future<void> _dismiss(
    BuildContext context,
    WidgetRef ref,
    SyncConflict conflict,
  ) async {
    try {
      await ref
          .read(syncPairServiceProvider)
          .resolveConflict(conflict.id, 'dismissed');
      ref.invalidate(pairConflictsProvider(pairId));
    } on Object catch (error) {
      debugPrint('[FolderSyncConflictRows] dismiss failed: $error');
      if (context.mounted) {
        showToneToast(
          context,
          message: 'The conflict could not be dismissed. Try again.',
          type: ToneToastType.error,
        );
      }
    }
  }

  Future<void> _resolve(
    BuildContext context,
    WidgetRef ref,
    SyncConflict conflict,
    String choice,
  ) async {
    try {
      await ref
          .read(folderSyncRunnerProvider)
          .resolveConflict(pairId, conflict, choice);
      ref.invalidate(pairConflictsProvider(pairId));
      if (context.mounted) {
        showToneToast(
          context,
          message: choice == 'both'
              ? 'Conflict resolved: both files kept.'
              : 'Conflict resolved: $choice kept.',
          type: ToneToastType.success,
        );
      }
    } on FolderSyncException catch (error) {
      if (context.mounted) {
        showToneToast(
          context,
          message: error.message,
          type: ToneToastType.error,
        );
      }
    } on Object catch (error) {
      if (context.mounted) {
        showToneToast(
          context,
          message: uiErrorMessage(
            error,
            fallback: 'The conflict could not be resolved. Try again.',
          ),
          type: ToneToastType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ToneGroupCard(
      children: [
        for (final conflict in conflicts)
          _ConflictRow(
            conflict: conflict,
            onSelected: (choice) => choice == 'dismiss'
                ? _dismiss(context, ref, conflict)
                : _resolve(context, ref, conflict, choice),
          ),
      ],
    );
  }
}

String _side(SyncConflict conflict) {
  try {
    final decoded = jsonDecode(conflict.localMetaJson);
    if (decoded is Map && decoded['side'] != null) {
      return decoded['side'].toString();
    }
  } catch (_) {
    // fall through
  }
  return 'unknown';
}

String _capitalize(String value) {
  if (value.isEmpty) return value;
  return '${value[0].toUpperCase()}${value.substring(1)}';
}

class _ConflictRow extends StatelessWidget {
  const _ConflictRow({required this.conflict, required this.onSelected});

  final SyncConflict conflict;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final side = _capitalize(_side(conflict));
    final resolution = _capitalize(conflict.resolution);
    return Container(
      constraints: const BoxConstraints(minHeight: 84),
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(conflict.path, style: context.toneRowTitle),
                const SizedBox(height: 2),
                Text(
                  '$side side · $resolution',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.toneBody.copyWith(
                    fontSize: 12.5,
                    height: 17 / 12.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: PopupMenuButton<String>(
              tooltip: 'Resolve conflict',
              padding: EdgeInsets.zero,
              onSelected: onSelected,
              color: mono.tab,
              elevation: 8,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ToneRadius.floating),
                side: BorderSide(color: mono.line),
              ),
              constraints: const BoxConstraints(minWidth: 240),
              icon: QuietIcon('ellipsis', size: 20, color: mono.ink),
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'local',
                  height: 44,
                  child: _ConflictMenuItem(icon: 'laptop', label: 'Keep local'),
                ),
                PopupMenuItem(
                  value: 'remote',
                  height: 44,
                  child: _ConflictMenuItem(icon: 'cloud', label: 'Keep remote'),
                ),
                PopupMenuItem(
                  value: 'both',
                  height: 44,
                  child: _ConflictMenuItem(icon: 'copy', label: 'Keep both'),
                ),
                PopupMenuItem(
                  value: 'dismiss',
                  height: 44,
                  child: _ConflictMenuItem(icon: 'x', label: 'Dismiss'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ConflictMenuItem extends StatelessWidget {
  const _ConflictMenuItem({required this.icon, required this.label});

  final String icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Row(
      children: [
        QuietGlyph(icon, size: 18, color: mono.ink),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 14.5,
            height: 20 / 14.5,
            color: mono.ink,
          ),
        ),
      ],
    );
  }
}
