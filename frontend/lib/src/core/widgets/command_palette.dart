import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'tone/tone_tokens.dart';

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

/// Command palette overlay activated via Cmd/Ctrl+P.
///
/// A floating 640 px panel near the top of the dimmed window: hairline edge,
/// a borderless search line, grouped commands and the selected row on a 6%
/// ink tint. The empty state says "No matching commands".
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
    _announceSelected();
  }

  void _navigateDown() {
    if (_filtered.isEmpty) return;
    setState(() {
      _selectedIndex = (_selectedIndex + 1).clamp(0, _filtered.length - 1);
    });
    _scrollToSelected();
    _announceSelected();
  }

  /// The focus stays in the search line, so a screen reader is told which
  /// command the arrow keys reached.
  void _announceSelected() {
    if (!MediaQuery.supportsAnnounceOf(context)) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        _filtered[_selectedIndex].label,
        Directionality.of(context),
      ),
    );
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
    final mono = context.mono;
    final windowSize = MediaQuery.sizeOf(context);
    final top = (windowSize.height * 2 / 15).clamp(24.0, 120.0);
    final panelWidth = (windowSize.width - 32).clamp(0.0, 640.0).toDouble();

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _dismiss,
        child: ColoredBox(
          color: mono.canvas.withValues(alpha: 0.80),
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: top),
              child: GestureDetector(
                onTap: () {},
                child: Container(
                  key: const ValueKey('command.palette.panel'),
                  width: panelWidth,
                  constraints: BoxConstraints(
                    maxHeight: (windowSize.height - top - 24)
                        .clamp(0, 752)
                        .toDouble(),
                  ),
                  decoration: BoxDecoration(
                    color: mono.canvas,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: context.toneFloatShadow,
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: mono.line),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: 46,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              children: [
                                QuietGlyph(
                                  'search',
                                  size: 16,
                                  color: mono.faint,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: _controller,
                                    focusNode: _focusNode,
                                    autofocus: true,
                                    cursorColor: mono.ink,
                                    onChanged: (_) => _filter(),
                                    style: TextStyle(
                                      fontFamily: 'Inter',
                                      fontSize: 15,
                                      height: 20 / 15,
                                      color: mono.ink,
                                    ),
                                    decoration:
                                        InputDecoration.collapsed(
                                          hintText: 'Type a command...',
                                          hintStyle: TextStyle(
                                            fontFamily: 'Inter',
                                            fontSize: 15,
                                            height: 20 / 15,
                                            color: mono.faint,
                                          ),
                                        ).copyWith(
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          disabledBorder: InputBorder.none,
                                          errorBorder: InputBorder.none,
                                          focusedErrorBorder: InputBorder.none,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Divider(height: 1, thickness: 1, color: mono.line),
                        Flexible(
                          child: _filtered.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    20,
                                    16,
                                    23,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'No matching commands',
                                      style: context.toneBody.copyWith(
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  controller: _scrollController,
                                  padding: const EdgeInsets.fromLTRB(
                                    0,
                                    7,
                                    0,
                                    8,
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
                                              4,
                                            ),
                                            child: Text(
                                              cmd.category,
                                              style: TextStyle(
                                                fontFamily: 'Inter',
                                                fontSize: 12,
                                                height: 16 / 12,
                                                fontWeight: FontWeight.w500,
                                                color: mono.subtle,
                                              ),
                                            ),
                                          ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                          child: Semantics(
                                            button: true,
                                            selected: selected,
                                            child: InkWell(
                                              onTap: () {
                                                Navigator.of(context)
                                                    .maybePop();
                                                cmd.onInvoke();
                                              },
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              child: Ink(
                                                decoration: BoxDecoration(
                                                  color: selected
                                                      ? mono.ink.withValues(
                                                          alpha: 0.06,
                                                        )
                                                      : Colors.transparent,
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: SizedBox(
                                                  height: 38,
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          left: 10,
                                                          right: 7,
                                                        ),
                                                    child: Row(
                                                      children: [
                                                        QuietGlyph(
                                                          cmd.glyph,
                                                          size: 16,
                                                          color: selected
                                                              ? mono.ink
                                                              : mono.muted,
                                                        ),
                                                        const SizedBox(
                                                          width: 12,
                                                        ),
                                                        Expanded(
                                                          child: Text(
                                                            cmd.label,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              fontFamily:
                                                                  'Inter',
                                                              fontSize: 14,
                                                              height: 20 / 14,
                                                              fontWeight:
                                                                  selected
                                                                  ? FontWeight
                                                                        .w600
                                                                  : FontWeight
                                                                        .w500,
                                                              color: mono.ink,
                                                            ),
                                                          ),
                                                        ),
                                                        if (cmd.shortcut !=
                                                            null)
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
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 11.5,
          height: 16 / 11.5,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
          color: context.mono.faint,
        ),
      ),
    );
  }
}
