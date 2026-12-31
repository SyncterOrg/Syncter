import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_tokens.dart';

/// Loading skeleton card (design `skeleton`): raised placeholder blocks in the
/// same row rhythm as list rows (static, no animation so tests settle).
class ToneSkeleton extends StatelessWidget {
  const ToneSkeleton({
    super.key,
    this.rows = 3,
    this.rowHeight = 64,
    this.semanticsLabel,
  });

  final int rows;
  final double rowHeight;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final card = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      // On a short screen the last rows are cut, as the list they stand for.
      child: SingleChildScrollView(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < rows; i++)
              SizedBox(
                height: rowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: mono.raised,
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FractionallySizedBox(
                              widthFactor: i.isEven ? 0.5 : 0.42,
                              child: Container(
                                height: 12,
                                decoration: BoxDecoration(
                                  color: mono.raised,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            FractionallySizedBox(
                              widthFactor: 0.3,
                              child: Container(
                                height: 10,
                                decoration: BoxDecoration(
                                  color: mono.raised,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 64),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (semanticsLabel == null) return card;
    return Semantics(
      label: semanticsLabel,
      liveRegion: true,
      child: ExcludeSemantics(child: card),
    );
  }
}

/// Skeleton block for custom loading layouts.
class ToneSkeletonBlock extends StatelessWidget {
  const ToneSkeletonBlock({
    super.key,
    this.width,
    this.height = 12,
    this.radius = 6,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.mono.raised,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}
