import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/desktop/desktop_native_stub.dart'
    if (dart.library.io) '../../../core/desktop/desktop_native_io.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_toast.dart';

/// The syncter program inside this app; null on phones, on the web and in a
/// debug build without one.
final String? bundledCommandLineTool = nativeCommandLineToolPath();

/// "Command line" on computers: the one thing to do so that `syncter` works in
/// a terminal. [tool] is the path of the program inside this app.
class CommandLineRow extends StatelessWidget {
  const CommandLineRow({
    super.key,
    required this.tool,
    required this.minHeight,
  });

  final String tool;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final text = windows ? _folderOf(tool) : '${_quoted(tool)} install';
    return ToneListRow(
      title: 'Command line',
      subtitle: windows
          ? 'To use syncter in a terminal, add this folder to Path:\n$text'
          : 'To use syncter in a terminal, run this there once:\n$text',
      subtitleMaxLines: 8,
      minHeight: minHeight,
      trailingChevron: false,
      trailing: ToneRowAction(
        label: 'Copy',
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: text));
          if (!context.mounted) return;
          showToneToast(
            context,
            message: windows ? 'Folder copied' : 'Command copied',
            type: ToneToastType.success,
          );
        },
      ),
    );
  }
}

String _folderOf(String path) => path.substring(0, path.lastIndexOf(r'\'));

/// [path] as one word of a shell command.
String _quoted(String path) => RegExp(r'^[\w./-]+$').hasMatch(path)
    ? path
    : "'${path.replaceAll("'", r"'\''")}'";
