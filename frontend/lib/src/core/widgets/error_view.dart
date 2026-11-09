import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/user_facing_errors.dart';

/// Visual weight for an [ErrorView].
enum ErrorViewTone {
  /// A failed operation. Uses the theme error color.
  error,

  /// A recoverable problem the user should notice. Uses the warning color.
  warning,

  /// An empty or informational state. Uses the primary surface color.
  neutral,
}

/// Shared inline failure / empty-state card.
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
  final IconData? icon;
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
    this.icon,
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
    this.icon = Icons.history_toggle_off_rounded,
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.appTheme;
    final (
      Color accent,
      Color surface,
      IconData fallbackIcon,
    ) = switch (widget.tone) {
      ErrorViewTone.error => (
        colorScheme.error,
        tokens.dangerSurface,
        Icons.error_outline_rounded,
      ),
      ErrorViewTone.warning => (
        tokens.warning,
        tokens.warningSurface,
        Icons.warning_amber_rounded,
      ),
      ErrorViewTone.neutral => (
        colorScheme.primary,
        colorScheme.surfaceContainerHigh,
        Icons.info_outline_rounded,
      ),
    };
    final icon = widget.icon ?? fallbackIcon;
    final padding = widget.compact ? 12.0 : 16.0;
    final detailsText = _detailsText;
    final canShowDetails = widget.showDetails && detailsText.isNotEmpty;
    final hasActions = widget.onRetry != null || widget.onAction != null;

    return Container(
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(widget.compact ? 12 : 16),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: widget.compact ? 28 : 34,
            height: widget.compact ? 28 : 34,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: widget.compact ? 16 : 19, color: accent),
          ),
          const SizedBox(width: 10),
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
                        style:
                            (widget.compact
                                    ? theme.textTheme.titleSmall
                                    : theme.textTheme.titleMedium)
                                ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _message,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.82),
                          height: 1.35,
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
                        FilledButton.tonalIcon(
                          onPressed: widget.onRetry,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(widget.retryLabel),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                        ),
                      if (widget.actionLabel != null && widget.onAction != null)
                        OutlinedButton(
                          onPressed: widget.onAction,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                          child: Text(widget.actionLabel!),
                        ),
                    ],
                  ),
                ],
                if (canShowDetails) ...[
                  const SizedBox(height: 2),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () =>
                          setState(() => _showDetails = !_showDetails),
                      icon: Icon(
                        _showDetails
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                      ),
                      label: Text(_showDetails ? 'Hide details' : 'Details'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        tapTargetSize: MaterialTapTargetSize.padded,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                  ),
                  if (_showDetails)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colorScheme.surface.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colorScheme.outlineVariant),
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            detailsText,
                            style: context.codeTextStyle(
                              theme.textTheme.bodySmall,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.82,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
