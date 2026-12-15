import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import 'tone_tokens.dart';

/// One-time code boxes (`code_input` in the design): digits stay in a hidden
/// text field layered over the boxes so the keyboard and paste still work.
class ToneCodeInput extends StatefulWidget {
  const ToneCodeInput({
    super.key,
    required this.controller,
    this.length = 6,
    this.boxSize = 46,
    this.gap = 10,
    this.error = false,
    this.fieldKey,
    this.onChanged,
    this.semanticsLabel,
  });

  final TextEditingController controller;
  final int length;
  final double boxSize;
  final double gap;
  final bool error;
  final Key? fieldKey;
  final ValueChanged<String>? onChanged;
  final String? semanticsLabel;

  @override
  State<ToneCodeInput> createState() => _ToneCodeInputState();
}

class _ToneCodeInputState extends State<ToneCodeInput> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    widget.controller.addListener(_onText);
  }

  @override
  void didUpdateWidget(covariant ToneCodeInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    widget.controller.removeListener(_onText);
    _focus.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final text = widget.controller.text;
    final activeIndex = _focus.hasFocus ? text.length : -1;
    return Semantics(
      label: widget.semanticsLabel ?? 'Code, ${widget.length} digits',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gap = widget.gap;
          final maxBox = constraints.hasBoundedWidth
              ? (constraints.maxWidth - gap * (widget.length - 1)) /
                    widget.length
              : widget.boxSize;
          final boxSize = maxBox < widget.boxSize ? maxBox : widget.boxSize;
          return SizedBox(
            height: boxSize + 6,
            child: Stack(
              children: [
                IgnorePointer(
                  child: ExcludeSemantics(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < widget.length; i++) ...[
                          if (i > 0) SizedBox(width: gap),
                          Container(
                            width: boxSize,
                            height: boxSize,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: mono.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: widget.error
                                    ? ToneRole.rose.accent(brightness)
                                    : i == activeIndex
                                    ? ToneRole.device.accent(brightness)
                                    : mono.line,
                                width: widget.error || i == activeIndex
                                    ? 1.5
                                    : 1,
                              ),
                            ),
                            child: Text(
                              i < text.length ? text[i] : '',
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 20,
                                height: 1,
                                fontWeight: FontWeight.w600,
                                color: mono.ink,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Opacity(
                    opacity: 0.01,
                    child: TextField(
                      key: widget.fieldKey,
                      controller: widget.controller,
                      focusNode: _focus,
                      maxLength: widget.length,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(widget.length),
                      ],
                      maxLengthEnforcement: MaxLengthEnforcement.enforced,
                      autocorrect: false,
                      showCursor: false,
                      cursorColor: Colors.transparent,
                      style: const TextStyle(
                        color: Colors.transparent,
                        fontSize: 1,
                      ),
                      decoration: const InputDecoration.collapsed(hintText: ''),
                      onChanged: widget.onChanged,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
