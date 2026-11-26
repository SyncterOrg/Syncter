import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_icons.dart';
import 'quiet_ui.dart';

/// A command that can be executed from the palette.
@immutable
class PaletteCommand {
  final String id;
  final String label;
  final String category;
  final String glyph;
  final List<String> keywords;
  final VoidCallback onInvoke;
  final String? shortcut;

  const PaletteCommand({
    required this.id,
    required this.label,
    required this.category,
    required this.glyph,
    this.keywords = const [],
    required this.onInvoke,
    this.shortcut,
  });
}

/// A quiet command palette overlay activated via Cmd/Ctrl+P.
///
/// One canvas surface with a hairline edge, a borderless search line and
/// flat rows. Selection is a 6% ink background plus a weight change; category
/// labels are plain text, not uppercase eyebrows.
class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.commands, this.onDismiss});

  final List<PaletteCommand> commands;
  final VoidCallback? onDismiss;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  int _selectedIndex = 0;
  List<PaletteCommand> _filtered = [];
  final _itemKeys = <String, GlobalKey>{};
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _filtered = widget.commands.toList();
    _focusNode.requestFocus();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _filter() {
    final query = _controller.text.toLowerCase().trim();
    setState(() {
      _filtered = query.isEmpty
          ? widget.commands.toList()
          : widget.commands.where((cmd) {
              final label = cmd.label.toLowerCase();
              final cat = cmd.category.toLowerCase();
              final kw = cmd.keywords.join(' ').toLowerCase();
              return label.contains(query) ||
                  cat.contains(query) ||
                  kw.contains(query);
            }).toList();
      _selectedIndex = 0;
    });
    _itemKeys.removeWhere((id, _) => !_filtered.any((c) => c.id == id));
    _scrollToSelected();
  }

  void _invokeSelected() {
    if (_filtered.isEmpty) return;
    final cmd = _filtered[_selectedIndex];
    Navigator.of(context).maybePop();
    cmd.onInvoke();
  }

  void _navigateUp() {
    if (_filtered.isEmpty) return;
    setState(() {
      _selectedIndex = (_selectedIndex - 1).clamp(0, _filtered.length - 1);
    });
    _scrollToSelected();
  }

  void _navigateDown() {
    if (_filtered.isEmpty) return;
    setState(() {
      _selectedIndex = (_selectedIndex + 1).clamp(0, _filtered.length - 1);
    });
    _scrollToSelected();
  }

  void _dismiss() {
    widget.onDismiss?.call();
    Navigator.of(context).maybePop();
  }

  void _scrollToSelected() {
    if (!mounted || _filtered.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _filtered.isEmpty) return;
      final itemKey = _itemKeys[_filtered[_selectedIndex].id];
      if (itemKey?.currentContext != null) {
        Scrollable.ensureVisible(
          itemKey!.currentContext!,
          duration: const Duration(milliseconds: 80),
          curve: Curves.easeOut,
          alignment: 0.15,
        );
      }
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _navigateDown();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _navigateUp();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      _invokeSelected();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final windowSize = MediaQuery.sizeOf(context);

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _dismiss,
        child: ColoredBox(
          color: context.quietCanvas.withValues(alpha: 0.80),
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Material(
                color: context.quietCanvas,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.quietHair),
                ),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (windowSize.height - 32)
                        .clamp(0, 420)
                        .toDouble(),
                  ),
                  child: SizedBox(
                    width: (windowSize.width - 32).clamp(0, 560).toDouble(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 15, 16, 11),
                          child: Row(
                            children: [
                              QuietIcon(
                                'search',
                                size: 16,
                                color: context.quietFaint,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _controller,
                                  focusNode: _focusNode,
                                  autofocus: true,
                                  cursorColor: context.quietInk,
                                  onChanged: (_) => _filter(),
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: 15,
                                    height: 1.3,
                                    color: context.quietInk,
                                  ),
                                  decoration: InputDecoration.collapsed(
                                    hintText: 'Type a command...',
                                    hintStyle: TextStyle(
                                      fontFamily: 'Inter',
                                      fontSize: 15,
                                      height: 1.3,
                                      color: context.quietSubtle,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: context.quietHair,
                        ),
                        Flexible(
                          child: _filtered.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    20,
                                    16,
                                    24,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'No matching commands',
                                      style: context.quietBodySm,
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  shrinkWrap: true,
                                  itemCount: _filtered.length,
                                  itemBuilder: (context, index) {
                                    final cmd = _filtered[index];
                                    final selected = index == _selectedIndex;
                                    final showHeader =
                                        index == 0 ||
                                        _filtered[index - 1].category !=
                                            cmd.category;

                                    return Column(
                                      key: _itemKeys.putIfAbsent(
                                        cmd.id,
                                        () => GlobalKey(),
                                      ),
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (showHeader)
                                          Padding(
                                            padding: EdgeInsets.fromLTRB(
                                              16,
                                              index == 0 ? 2 : 14,
                                              16,
                                              5,
                                            ),
                                            child: Text(
                                              cmd.category,
                                              style: context.quietLabel
                                                  .copyWith(
                                                    fontSize: 12,
                                                    color: context.quietSubtle,
                                                  ),
                                            ),
                                          ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 1,
                                          ),
                                          child: InkWell(
                                            onTap: () {
                                              Navigator.of(context).maybePop();
                                              cmd.onInvoke();
                                            },
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            child: Ink(
                                              decoration: BoxDecoration(
                                                color: selected
                                                    ? context.quietInk
                                                          .withValues(
                                                            alpha: 0.06,
                                                          )
                                                    : Colors.transparent,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      minHeight: 44,
                                                    ),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 10,
                                                      ),
                                                  child: Row(
                                                    children: [
                                                      QuietIcon(
                                                        cmd.glyph,
                                                        size: 16,
                                                        color: selected
                                                            ? context.quietInk
                                                            : context
                                                                  .quietMuted,
                                                      ),
                                                      const SizedBox(width: 12),
                                                      Expanded(
                                                        child: Text(
                                                          cmd.label,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: context
                                                              .quietTitleSm
                                                              .copyWith(
                                                                fontSize: 14,
                                                                fontWeight:
                                                                    selected
                                                                    ? FontWeight
                                                                          .w600
                                                                    : FontWeight
                                                                          .w500,
                                                              ),
                                                        ),
                                                      ),
                                                      if (cmd.shortcut != null)
                                                        _ShortcutHint(
                                                          shortcut:
                                                              cmd.shortcut!,
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Renders a platform-appropriate keyboard shortcut as quiet text.
///
/// On macOS each modifier is rendered as the macOS symbol (⌘ ⇧ ⌥ ⌃); on other
/// platforms the modifier label is shown as text (Ctrl / Shift / Alt).
class _ShortcutHint extends StatelessWidget {
  const _ShortcutHint({required this.shortcut});

  final String shortcut;

  static const _macosMap = <String, String>{
    'Ctrl': '\u{2318}', // ⌘ Command
    'Shift': '\u{21E7}', // ⇧
    'Alt': '\u{2325}', // ⌥ Option
    'Meta': '\u{2318}', // ⌘
  };

  @override
  Widget build(BuildContext context) {
    final isMacOS = Theme.of(context).platform == TargetPlatform.macOS;

    final parts = shortcut.split('+');
    final label = parts
        .map((part) => isMacOS ? (_macosMap[part] ?? part) : part)
        .join(isMacOS ? '' : '+');

    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Text(
        label,
        style: context.quietHint.copyWith(
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
