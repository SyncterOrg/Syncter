import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// The look of [ToneGroupCard] for a list of any length: only the rows on
/// screen are built. One card around 100,000 rows would lay all of them out
/// before the first frame.
///
/// Wrap the scroll view in a [ToneListFade] to keep the card's fade-in.
class FilesRowsSliver extends StatelessWidget {
  const FilesRowsSliver({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    const corner = Radius.circular(ToneRadius.card);
    final radius = BorderRadius.circular(ToneRadius.card);
    return DecoratedSliver(
      decoration: BoxDecoration(color: mono.surface, borderRadius: radius),
      sliver: DecoratedSliver(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: mono.line),
          borderRadius: radius,
        ),
        sliver: SliverList.builder(
          itemCount: itemCount,
          itemBuilder: (context, index) => ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: index == 0 ? corner : Radius.zero,
              bottom: index == itemCount - 1 ? corner : Radius.zero,
            ),
            child: Stack(
              children: [
                itemBuilder(context, index),
                if (index > 0)
                  Positioned(
                    top: 0,
                    left: 16,
                    right: 0,
                    child: Divider(height: 1, thickness: 1, color: mono.line),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
