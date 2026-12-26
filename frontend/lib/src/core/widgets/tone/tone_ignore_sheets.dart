import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ignore/exclude_rules.dart';
import '../../ignore/ignore_detection_service.dart';
import '../../ignore/ignore_problem.dart';
import '../../ignore/pending_ignore_ask.dart';
import '../../platform_detection.dart';
import 'tone_button.dart';
import 'tone_card.dart';
import 'tone_field.dart';
import 'tone_row.dart';
import 'tone_sheet.dart';

/// Keys the widget tests use to reach the sheets' contents.
const ignoreAddPathSheetKey = ValueKey<String>('ignore.addPathSheet');
const ignoreTypePatternSheetKey = ValueKey<String>('ignore.typePatternSheet');
const ignoreAskSheetKey = ValueKey<String>('ignore.askSheet');

enum _AddPathChoice { path, pattern }

enum _PathKind { file, folder }

/// Add path → (Choose a file or folder → Choose a file / Choose a folder →
/// the system picker) or Type a pattern.
///
/// Returns the entry the user added, or null when they cancelled. [pickPath]
/// opens the system picker; it returns the chosen path or null. [allowPath]
/// is false on the standalone web build, which has no local path picker.
/// Phones offer only a folder: their picker returns a copy of a file, and no
/// rule matches the path of that copy.
/// [canRead] tells whether a backup can read a typed pattern.
Future<ExcludeEntry?> showAddPathFlow(
  BuildContext context, {
  required bool allowPath,
  required ExcludePatternCheck canRead,
  required Future<String?> Function(bool file) pickPath,
}) async {
  final foldersOnly = isPhonePlatform();
  final choice = await showToneSheet<_AddPathChoice>(
    context,
    title: 'Add path',
    builder: (sheetContext) => Column(
      key: ignoreAddPathSheetKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            if (allowPath)
              ToneListRow(
                title: foldersOnly
                    ? 'Choose a folder'
                    : 'Choose a file or folder',
                leading: const ToneRowGlyph('folder'),
                height: 56,
                showChevron: true,
                onTap: () =>
                    Navigator.of(sheetContext).pop(_AddPathChoice.path),
              ),
            ToneListRow(
              title: 'Type a pattern',
              leading: const ToneRowGlyph('pencil'),
              height: 56,
              showChevron: true,
              onTap: () =>
                  Navigator.of(sheetContext).pop(_AddPathChoice.pattern),
            ),
          ],
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: 'Cancel',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return null;

  if (choice == _AddPathChoice.pattern) {
    final pattern = await showTypePatternSheet(context, canRead: canRead);
    return pattern == null ? null : ExcludeEntry.pattern(pattern);
  }

  if (foldersOnly) return _pathEntry(await pickPath(false));

  final kind = await showToneSheet<_PathKind>(
    context,
    title: 'Choose a file or folder',
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Choose a file',
              leading: const ToneRowGlyph('file'),
              height: 56,
              showChevron: true,
              onTap: () => Navigator.of(sheetContext).pop(_PathKind.file),
            ),
            ToneListRow(
              title: 'Choose a folder',
              leading: const ToneRowGlyph('folder'),
              height: 56,
              showChevron: true,
              onTap: () => Navigator.of(sheetContext).pop(_PathKind.folder),
            ),
          ],
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: 'Cancel',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(),
        ),
      ],
    ),
  );
  if (kind == null) return null;
  return _pathEntry(await pickPath(kind == _PathKind.file));
}

ExcludeEntry? _pathEntry(String? path) =>
    path == null || path.trim().isEmpty ? null : ExcludeEntry.path(path);

/// "Type a pattern": title, the subtitle, a Pattern field and
/// Add / Cancel. A pattern that no backup can read is refused in the sheet.
Future<String?> showTypePatternSheet(
  BuildContext context, {
  required ExcludePatternCheck canRead,
}) {
  return showToneSheet<String>(
    context,
    title: 'Type a pattern',
    subtitle:
        'Patterns match file and folder names, like *.tmp, node_modules or '
        'build/**.',
    builder: (sheetContext) =>
        _TypePatternBody(key: ignoreTypePatternSheetKey, canRead: canRead),
  );
}

class _TypePatternBody extends StatefulWidget {
  const _TypePatternBody({super.key, required this.canRead});

  final ExcludePatternCheck canRead;

  @override
  State<_TypePatternBody> createState() => _TypePatternBodyState();
}

class _TypePatternBodyState extends State<_TypePatternBody> {
  final _controller = TextEditingController();
  bool _checking = false;
  String? _refused;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  String get _pattern => _controller.text.trim();

  bool get _canAdd => _pattern.isNotEmpty && !_checking;

  Future<void> _add() async {
    if (!_canAdd) return;
    final pattern = _pattern;
    setState(() => _checking = true);
    final readable = await widget.canRead(pattern);
    if (!mounted) return;
    if (readable) {
      Navigator.of(context).pop(pattern);
      return;
    }
    setState(() {
      _checking = false;
      _refused = pattern;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          label: 'Pattern',
          controller: _controller,
          hint: '*.tmp',
          errorText: _refused == _pattern
              ? "This pattern can't be read. Check its brackets and "
                    'backslashes.'
              : null,
          autofocus: true,
          maxLength: 200,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _add(),
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: 'Add',
          expand: true,
          onPressed: _canAdd ? _add : null,
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Cancel',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// The ask-once sheet. Cannot be dismissed: the two
/// buttons are the only exits, and the system back gesture is blocked.
Future<void> showIgnoreAskSheet(
  BuildContext context, {
  required IgnoreFileType type,
  required bool sync,
  required ValueChanged<bool> onAnswer,
}) {
  final fileName = type.fileName;
  return showToneSheet<void>(
    context,
    title: 'Follow $fileName rules?',
    subtitle:
        'Skip files that $fileName lists. You can change this later in '
        'settings.',
    barrierDismissible: false,
    builder: (sheetContext) => PopScope(
      key: ignoreAskSheetKey,
      canPop: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneButton(
            label: 'Follow rules',
            expand: true,
            onPressed: () {
              onAnswer(true);
              Navigator.of(sheetContext).pop();
            },
          ),
          const SizedBox(height: 8),
          ToneButton(
            label: sync ? 'Sync everything' : 'Back up everything',
            kind: ToneButtonKind.quiet,
            height: 44,
            expand: true,
            onPressed: () {
              onAnswer(false);
              Navigator.of(sheetContext).pop();
            },
          ),
        ],
      ),
    ),
  );
}

/// Shows the ask-once sheet for whichever backup or sync pair the
/// [pendingIgnoreAskControllerProvider] holds. Mount it once per screen that
/// can raise a question; the deepest mounted presenter draws it, so nested
/// screens (first-run plan, pair editor) never stack two sheets.
class IgnoreAskPresenter extends ConsumerStatefulWidget {
  const IgnoreAskPresenter({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<IgnoreAskPresenter> createState() => _IgnoreAskPresenterState();
}

class _IgnoreAskPresenterState extends ConsumerState<IgnoreAskPresenter> {
  static final List<_IgnoreAskPresenterState> _mounted = [];

  IgnoreAskTarget? _showing;
  bool _pendingShown = false;

  bool get _active => _mounted.isNotEmpty && identical(_mounted.last, this);

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showCurrent());
  }

  @override
  void dispose() {
    _mounted.remove(this);
    if (_mounted.isNotEmpty) {
      final next = _mounted.last;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (next.mounted) next._showCurrent();
      });
    }
    super.dispose();
  }

  void _showCurrent() {
    if (!mounted || !_active) return;
    final target = ref.read(pendingIgnoreAskControllerProvider).current;
    if (target == null) {
      _showing = null;
      return;
    }
    if (target == _showing) return;
    _showing = target;
    unawaited(
      showIgnoreAskSheet(
        context,
        type: target.type,
        sync: target.isSyncPair,
        onAnswer: (follow) => ref
            .read(pendingIgnoreAskControllerProvider.notifier)
            .answer(follow),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(pendingIgnoreAskControllerProvider, (previous, next) {
      if (next.current == null) {
        _showing = null;
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _showCurrent());
    });
    if (!_pendingShown) {
      _pendingShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showCurrent());
    }
    return widget.child;
  }
}
