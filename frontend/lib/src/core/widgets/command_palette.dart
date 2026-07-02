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

  const PaletteCommand({
    required this.id,
    required this.label,
    required this.category,
    required this.icon,
    this.keywords = const [],
    required this.onInvoke,
  });
}

/// A glassmorphism command palette overlay activated via Cmd/Ctrl+P.
///
/// Renders a backdrop-filtered surface with a searchable command list.
class CommandPalette extends StatefulWidget {
  const CommandPalette({
    super.key,
    required this.commands,
    this.onDismiss,
  });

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
  }

  void _navigateDown() {
    if (_filtered.isEmpty) return;
    setState(() {
      _selectedIndex = (_selectedIndex + 1).clamp(0, _filtered.length - 1);
    });
  }

  void _dismiss() {
    widget.onDismiss?.call();
    Navigator.of(context).maybePop();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;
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

    return Focus(
      autofocus: true,
      focusNode: _focusNode,
      onKeyEvent: _onKey,
      child: GestureDetector(
        onTap: _dismiss,
        child: Material(
          color: Colors.black.withValues(alpha: 0.45),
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
                    width: 560,
                    constraints: const BoxConstraints(maxHeight: 420),
                    margin: const EdgeInsets.only(bottom: 200),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHigh
                          .withValues(alpha: appTheme.glassCardOpacity),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outlineVariant
                            .withValues(alpha: 0.50),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.40),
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
                                  color: colorScheme.onSurface
                                      .withValues(alpha: appTheme.mutedLow),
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
                                        .withValues(alpha: appTheme.borderOpacity),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: colorScheme.outlineVariant
                                        .withValues(alpha: appTheme.borderOpacity),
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
                                        color: colorScheme.onSurface
                                            .withValues(alpha: appTheme.mutedMedium),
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
                                      final showHeader = index == 0 ||
                                          _filtered[index - 1].category != cmd.category;

                                      return Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (showHeader)
                                            Padding(
                                              padding: const EdgeInsets.fromLTRB(
                                                  16, 8, 16, 2),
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
                                          Container(
                                            margin: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: selected
                                                  ? colorScheme.primary
                                                      .withValues(alpha: 0.12)
                                                  : Colors.transparent,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: ListTile(
                                              dense: true,
                                              leading: Container(
                                                width: 32,
                                                height: 32,
                                                decoration: BoxDecoration(
                                                  color: selected
                                                      ? colorScheme.primary
                                                          .withValues(alpha: 0.18)
                                                      : colorScheme.surfaceContainer,
                                                  borderRadius: BorderRadius.circular(8),
                                                ),
                                                child: Icon(
                                                  cmd.icon,
                                                  size: 16,
                                                  color: selected
                                                      ? colorScheme.primary
                                                      : colorScheme.onSurface
                                                          .withValues(alpha: 0.62),
                                                ),
                                              ),
                                              title: Text(
                                                cmd.label,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: selected
                                                      ? FontWeight.w600
                                                      : FontWeight.w500,
                                                  color: colorScheme.onSurface,
                                                ),
                                              ),
                                              onTap: () {
                                                Navigator.of(context).maybePop();
                                                cmd.onInvoke();
                                              },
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
