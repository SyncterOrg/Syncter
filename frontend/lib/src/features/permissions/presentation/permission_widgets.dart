import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';

/// The "skipped" illustration. It is not in the shared
/// [ToneIllustrationSubject] list yet, so the permission screens load the
/// exported asset directly.
class SkippedIllustration extends StatelessWidget {
  const SkippedIllustration({super.key, this.size = 150});

  final double size;

  @override
  Widget build(BuildContext context) {
    final suffix = Theme.of(context).brightness == Brightness.dark
        ? 'dark'
        : 'light';
    return ExcludeSemantics(
      child: SvgPicture.asset(
        'assets/illustrations/skipped-$suffix.svg',
        width: size,
        height: size * 0.75,
      ),
    );
  }
}

/// Opens the OS page where Local Network access can be turned on.
Future<void> openLocalNetworkSettings() async {
  final uri = Uri.parse(
    defaultTargetPlatform == TargetPlatform.macOS
        ? 'x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork'
        : 'app-settings:',
  );
  try {
    await launchUrl(uri);
  } on Object catch (error) {
    debugPrint('[Permissions] local network settings failed: $error');
  }
}

String _fileTitle(String path) {
  final name = p.posix.basename(path.trim());
  return name.isEmpty ? path : name;
}

String _fileParentPath(String path) {
  final parent = p.posix.dirname(path.trim());
  if (parent.isEmpty || parent == '.' || parent == '/') return path;
  return parent;
}

/// List of skipped files (phone sheet, desktop side panel).
Future<void> showSkippedFilesSheet(
  BuildContext context, {
  required List<BackupPathIssue> skipped,
  required int skippedCount,
  required String backupName,
  VoidCallback? onTryAgain,
  VoidCallback? onAlwaysSkip,
}) {
  return showToneSheet<void>(
    context,
    title: skippedFilesTitle(skippedCount),
    subtitle: skippedFilesBody(backupName),
    builder: (sheetContext) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ToneGroupCard(
            children: [
              for (final item in skipped)
                ToneListRow(
                  title: _fileTitle(item.path),
                  subtitle:
                      '${skippedReasonLabel(item.reason)} · '
                      '${friendlyFolderPath(_fileParentPath(item.path))}',
                  leading: ToneRowGlyph(skippedReasonIcon(item.reason)),
                  showChevron: false,
                  height: 64,
                ),
            ],
          ),
          const SizedBox(height: 20),
          ToneButton(
            label: 'Try again',
            icon: 'refresh-cw',
            height: 48,
            expand: true,
            onPressed: onTryAgain == null
                ? null
                : () {
                    Navigator.of(sheetContext).pop();
                    onTryAgain();
                  },
          ),
          // The exclude-rule store arrives in E2; until then the button is
          // withheld rather than drawn dead.
          if (onAlwaysSkip != null) ...[
            const SizedBox(height: 6),
            _SheetTextLink(
              label: 'Always skip these files',
              onTap: () {
                Navigator.of(sheetContext).pop();
                onAlwaysSkip();
              },
            ),
          ],
        ],
      );
    },
  );
}

/// List of chosen folders that could not be read.
Future<void> showUnreadableFoldersSheet(
  BuildContext context, {
  required List<BackupPathIssue> unreadable,
  VoidCallback? onTryAgain,
  VoidCallback? onChangeFolders,
}) {
  return showToneSheet<void>(
    context,
    title: unreadableFoldersSheetTitle(unreadable.length),
    subtitle: unreadableFoldersBody(),
    builder: (sheetContext) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ToneGroupCard(
            children: [
              for (final item in unreadable)
                ToneListRow(
                  title: friendlyFolderName(item.path),
                  subtitle: item.target == null
                      ? '${skippedReasonLabel(item.reason)} · '
                            '${friendlyFolderPath(item.path)}'
                      : 'This is a link. Choose '
                            '${friendlyFolderPath(item.target!)} instead',
                  leading: const ToneRowGlyph('folder'),
                  showChevron: false,
                  height: 64,
                ),
            ],
          ),
          const SizedBox(height: 20),
          ToneButton(
            label: 'Try again',
            icon: 'refresh-cw',
            height: 48,
            expand: true,
            onPressed: onTryAgain == null
                ? null
                : () {
                    Navigator.of(sheetContext).pop();
                    onTryAgain();
                  },
          ),
          if (onChangeFolders != null) ...[
            const SizedBox(height: 6),
            _SheetTextLink(
              label: 'Change folders',
              onTap: () {
                Navigator.of(sheetContext).pop();
                onChangeFolders();
              },
            ),
          ],
        ],
      );
    },
  );
}

class _SheetTextLink extends StatelessWidget {
  const _SheetTextLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13.5,
                height: 20 / 13.5,
                fontWeight: FontWeight.w600,
                color: context.mono.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
