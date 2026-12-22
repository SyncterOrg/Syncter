import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/command_palette.dart';
import '../application/workspace_providers.dart';

/// The palette's "New backup" command. A workspace offers it only to a role
/// that creates backups, once this device holds the team key. Personal
/// always offers it.
List<PaletteCommand> newBackupPaletteCommands(
  WidgetRef ref, {
  required VoidCallback onInvoke,
}) {
  final offered =
      ref.read(activeSpaceProvider).isEmpty ||
      (ref.read(canStartBackupInSpaceProvider).asData?.value ?? false);
  if (!offered) return const [];
  return [
    PaletteCommand(
      id: 'add-repository',
      label: 'New backup',
      category: 'Backups',
      glyph: 'circle-plus',
      keywords: const ['add', 'new', 'create', 'backup'],
      onInvoke: onInvoke,
    ),
  ];
}
