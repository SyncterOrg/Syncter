import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/user_facing_errors.dart';
import 'app_icons.dart';
import 'tone/tone_button.dart';
import 'tone/tone_icon.dart';
import 'tone/tone_tokens.dart';

/// Visual weight for an [ErrorView].
enum ErrorViewTone {
  /// A failed operation. Uses the rose role.
  error,

  /// A recoverable problem the user should notice. Uses the amber role.
  warning,

  /// An empty or informational state. Uses the device role.
  neutral,
}

/// Shared inline failure / empty-state banner (design MSG-3 `ErrorView`): a
/// surface card with a tinted accent edge, an I3 glyph, a title, a message,
/// optional secondary buttons and the Details disclosure.
///
/// The friendly sentence always comes from [uiErrorMessage] unless the caller
/// supplies an already-authored [message]. Raw exception text is only rendered
/// behind an explicit "Details" disclosure so restic/FFI internals do not leak
/// into the main UI.
class ErrorView extends StatefulWidget {
  final String title;
  final Object? error;
  final String? message;
  final VoidCallback? onRetry;
  final String retryLabel;
  final String? details;
  final bool showDetails;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? glyph;
  final bool compact;
  final ErrorViewTone tone;

  const ErrorView({
    super.key,
    required this.title,
    this.error,
    this.message,
    this.onRetry,
    this.retryLabel = 'Retry',
    this.details,
    this.showDetails = true,
    this.actionLabel,
    this.onAction,
    this.glyph,
    this.compact = false,
    this.tone = ErrorViewTone.error,
  });

  /// An empty state: no error object, no retry, neutral tone.
  const ErrorView.empty({
    super.key,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.glyph = 'history',
    this.compact = false,
  }) : error = null,
       onRetry = null,
       retryLabel = 'Retry',
       details = null,
       showDetails = false,
       tone = ErrorViewTone.neutral;

  @override
  State<ErrorView> createState() => _ErrorViewState();
}

class _ErrorViewState extends State<ErrorView> {
  bool _showDetails = false;

  @override
  void didUpdateWidget(covariant ErrorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.error != widget.error ||
        oldWidget.details != widget.details) {
      _showDetails = false;
    }
  }

  String get _message {
    final provided = widget.message?.trim() ?? '';
    if (provided.isNotEmpty) return provided;
    final error = widget.error;
    if (error != null) return uiErrorMessage(error);
    return 'Please try again.';
  }

  String get _detailsText {
    final provided = widget.details?.trim() ?? '';
    if (provided.isNotEmpty) return provided;
    final error = widget.error;
    return error == null ? '' : uiErrorDetails(error);
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final (role, accent, fallbackGlyph) = switch (widget.tone) {
      ErrorViewTone.error => (
        ToneRole.rose,
        ToneRole.rose.accent(brightness),
        'circle-alert',
      ),
      ErrorViewTone.warning => (
        ToneRole.amber,
        ToneRole.amber.accent(brightness),
        'triangle-alert',
      ),
      ErrorViewTone.neutral => (
        ToneRole.device,
        ToneRole.device.accent(brightness),
        'info',
      ),
    };
    final glyph = widget.glyph ?? fallbackGlyph;
    final padding = widget.compact ? 12.0 : 14.0;
    final iconSize = widget.compact ? 28.0 : 32.0;
    final detailsText = _detailsText;
    final canShowDetails = widget.showDetails && detailsText.isNotEmpty;
    final hasActions = widget.onRetry != null || widget.onAction != null;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        borderRadius: BorderRadius.circular(widget.compact ? 14 : 16),
        border: Border.all(color: accent),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(color: accent.withValues(alpha: 0.07)),
          ),
          Padding(
            padding: EdgeInsets.all(padding),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: iconSize,
                  height: iconSize,
                  child: Center(
                    child: ToneIcon(
                      glyph,
                      size: iconSize,
                      role: role,
                      color: accent,
                    ),
                  ),
                ),
                SizedBox(width: widget.compact ? 10 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        liveRegion: true,
                        container: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 14.5,
                                height: 20 / 14.5,
                                fontWeight: FontWeight.w700,
                                color: mono.ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _message,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13,
                                height: 17 / 13,
                                fontWeight: FontWeight.w400,
                                color: mono.ink.withValues(alpha: 0.82),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hasActions) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (widget.onRetry != null)
                              ToneButton(
                                label: widget.retryLabel,
                                icon: 'refresh-cw',
                                kind: ToneButtonKind.secondary,
                                compact: true,
                                onPressed: widget.onRetry,
                              ),
                            if (widget.actionLabel != null &&
                                widget.onAction != null)
                              ToneButton(
                                label: widget.actionLabel!,
                                kind: ToneButtonKind.secondary,
                                compact: true,
                                onPressed: widget.onAction,
                              ),
                          ],
                        ),
                      ],
                      if (canShowDetails) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Semantics(
                            button: true,
                            label: _showDetails ? 'Hide details' : 'Details',
                            onTap: () =>
                                setState(() => _showDetails = !_showDetails),
                            excludeSemantics: true,
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _showDetails = !_showDetails),
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    QuietGlyph(
                                      _showDetails
                                          ? 'chevron-up'
                                          : 'chevron-down',
                                      size: 16,
                                      color: mono.muted,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _showDetails ? 'Hide details' : 'Details',
                                      style: TextStyle(
                                        fontFamily: 'Inter',
                                        fontSize: 13,
                                        height: 18 / 13,
                                        fontWeight: FontWeight.w600,
                                        color: mono.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_showDetails) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: mono.canvas,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: mono.line),
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 160),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  detailsText,
                                  style: TextStyle(
                                    fontFamily: 'JetBrains Mono',
                                    fontSize: 11,
                                    height: 16 / 11,
                                    color: mono.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
