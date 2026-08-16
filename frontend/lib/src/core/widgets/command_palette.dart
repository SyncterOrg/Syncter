import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// A command that can be executed from the palette.
@immutable
class PaletteCommand {
  final String id;
  final String label;
  final String category;
  final IconData icon;
  final List<String> keywords;
  final VoidCallback onInvoke;
  final String? shortcut;

  const PaletteCommand({
    required this.id,
    required this.label,
    required this.category,
    required this.icon,
    this.keywords = const [],
    required this.onInvoke,
    this.shortcut,
  });
}

/// A glassmorphism command palette overlay activated via Cmd/Ctrl+P.
///
/// Renders a backdrop-filtered surface with a searchable command list.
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
    final appTheme = context.appTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final sigma = appTheme.glassBlurSigma;
    final windowSize = MediaQuery.sizeOf(context);

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        onTap: _dismiss,
        child: Material(
          color: colorScheme.surface.withValues(alpha: 0.65),
          child: Stack(
            children: [
              if (sigma > 0)
                BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                  child: const SizedBox.expand(),
                ),
              Center(
                child: GestureDetector(
                  onTap: () {},
                  child: Container(
                    width: (windowSize.width - 32).clamp(0, 560).toDouble(),
                    constraints: BoxConstraints(
                      maxHeight: (windowSize.height - 32)
                          .clamp(0, 420)
                          .toDouble(),
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHigh.withValues(
                        alpha: appTheme.glassCardOpacity,
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.50,
                        ),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black,
                          blurRadius: 40,
                          offset: const Offset(0, 20),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(15),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                            child: TextField(
                              controller: _controller,
                              focusNode: _focusNode,
                              autofocus: true,
                              onChanged: (_) => _filter(),
                              style: TextStyle(
                                fontSize: 15,
                                color: colorScheme.onSurface,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Type a command...',
                                hintStyle: TextStyle(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: appTheme.mutedLow,
                                  ),
                                ),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  color: colorScheme.primary,
                                  size: 20,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: colorScheme.outlineVariant
                                        .withValues(
                                          alpha: appTheme.borderOpacity,
                                        ),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: colorScheme.outlineVariant
                                        .withValues(
                                          alpha: appTheme.borderOpacity,
                                        ),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: colorScheme.primary,
                                    width: 1.4,
                                  ),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 13,
                                ),
                                filled: true,
                                fillColor: colorScheme.surfaceContainerLow,
                              ),
                            ),
                          ),
                          Flexible(
                            child: _filtered.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.all(32),
                                    child: Text(
                                      'No matching commands',
                                      style: TextStyle(
                                        color: colorScheme.onSurface.withValues(
                                          alpha: appTheme.mutedMedium,
                                        ),
                                      ),
                                    ),
                                  )
                                : ListView.builder(
                                    padding: const EdgeInsets.only(bottom: 8),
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
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    16,
                                                    8,
                                                    16,
                                                    2,
                                                  ),
                                              child: Text(
                                                cmd.category,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  letterSpacing: 0.8,
                                                  color: colorScheme.primary
                                                      .withValues(alpha: 0.70),
                                                ),
                                              ),
                                            ),
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1,
                                            ),
                                            child: Ink(
                                              decoration: BoxDecoration(
                                                color: selected
                                                    ? colorScheme.primary
                                                          .withValues(
                                                            alpha: 0.12,
                                                          )
                                                    : Colors.transparent,
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: ListTile(
                                                dense: true,
                                                leading: Container(
                                                  width: 32,
                                                  height: 32,
                                                  decoration: BoxDecoration(
                                                    color: selected
                                                        ? colorScheme.primary
                                                              .withValues(
                                                                alpha: 0.18,
                                                              )
                                                        : colorScheme
                                                              .surfaceContainer,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                  ),
                                                  child: Icon(
                                                    cmd.icon,
                                                    size: 16,
                                                    color: selected
                                                        ? colorScheme.primary
                                                        : colorScheme.onSurface
                                                              .withValues(
                                                                alpha: 0.62,
                                                              ),
                                                  ),
                                                ),
                                                title: Text(
                                                  cmd.label,
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: selected
                                                        ? FontWeight.w600
                                                        : FontWeight.w500,
                                                    color:
                                                        colorScheme.onSurface,
                                                  ),
                                                ),
                                                trailing: cmd.shortcut != null
                                                    ? _ShortcutBadge(
                                                        shortcut: cmd.shortcut!,
                                                      )
                                                    : null,
                                                onTap: () {
                                                  Navigator.of(
                                                    context,
                                                  ).maybePop();
                                                  cmd.onInvoke();
                                                },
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
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders a platform-appropriate keyboard shortcut badge for palette items.
///
/// On macOS each modifier is rendered as a key-cap icon (⌘ ⇧ ⌥ ⌃) with the
/// macOS symbol. On other platforms the modifier label is shown as text
/// (Ctrl / Shift / Alt).
class _ShortcutBadge extends StatelessWidget {
  const _ShortcutBadge({required this.shortcut});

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
    final colorScheme = Theme.of(context).colorScheme;

    final parts = shortcut.split('+');

    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < parts.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: Text(
                  '+',
                  style: TextStyle(
                    fontSize: 9,
                    color: colorScheme.onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ),
            _KeyCap(
              label: isMacOS ? (_macosMap[parts[i]] ?? parts[i]) : parts[i],
              colorScheme: colorScheme,
            ),
          ],
        ],
      ),
    );
  }
}

/// A single key cap rendered as a small rounded rect, matching the macOS
/// key-cap aesthetic on all platforms.
class _KeyCap extends StatelessWidget {
  const _KeyCap({required this.label, required this.colorScheme});

  final String label;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final isSymbol = label.length == 1;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: isSymbol ? 4 : 5, vertical: 1),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer.withValues(alpha: 0.80),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.30),
          width: 0.5,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: isSymbol ? 11 : 10,
          fontWeight: FontWeight.w500,
          color: colorScheme.onSurface.withValues(alpha: 0.65),
        ),
      ),
    );
  }
}
