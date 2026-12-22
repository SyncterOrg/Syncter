import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_button.dart';
import 'tone_glow_card.dart';
import 'tone_illustration.dart';
import 'tone_tokens.dart';

/// The rose "Sync stopped" card at the top of a sync pair whose run stopped
/// because a whole folder can't be read or the other side can't be written.
///
/// The same card is drawn in amber when one side became empty:
/// [role] picks the tone, [illustration] the art (the amber card carries the
/// amber "skipped" art, never the rose error art) and [primaryIcon] the glyph
/// of the first button ("list" for Review).
///
/// Design geometry: 214 px tall on phones and 156 px at desktop width, a rose
/// dot with the caps label at the top-left, a 19/600 headline over two lines
/// (one on desktop), the body line, then the paired buttons; the error art
/// sits top-right over the rose glow.
class ToneSyncStoppedCard extends StatelessWidget {
  const ToneSyncStoppedCard({
    super.key,
    required this.title,
    required this.primaryLabel,
    required this.onPrimary,
    this.body = 'Nothing was changed.',
    this.onTryAgain,
    this.role = ToneRole.rose,
    this.illustration = ToneIllustrationSubject.error,
    this.primaryIcon = 'folder',
  });

  /// "Syncter can't read “Edits”" / "Syncter can't write to “Backup”".
  final String title;

  final String body;

  /// "Choose the folder again" / "Choose another folder",
  /// "Review".
  final String primaryLabel;

  final VoidCallback? onPrimary;

  /// Second button on the card; reruns the pair.
  final VoidCallback? onTryAgain;

  /// The card's tone: rose for a stopped folder, amber for an empty side.
  final ToneRole role;

  /// The picture top-right: the rose card's error art, the amber card's
  /// "skipped" art.
  final ToneIllustrationSubject illustration;

  final String primaryIcon;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = role.accent(brightness);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // The design picks its wide drawing at a 400 px card (phone
        // column is 342, left column is 520).
        final wide = width >= 400;
        final height = wide ? 156.0 : 214.0;
        // The glow centres on the art, like the design's G1 formula.
        final glow = Alignment(
          2 * (width - 100) / width - 1,
          1 - 2 * (64 / height),
        );
        final large = MediaQuery.textScalerOf(context).scale(10) > 10;
        final primary = ToneButton(
          label: primaryLabel,
          icon: primaryIcon,
          height: 40,
          // The design's 250 px button holds the caps label with the glyph;
          // the default 20 px side padding left 186 px and "Choose the folder
          // again" wrapped to two lines.
          compact: true,
          expand: true,
          onPressed: onPrimary,
        );
        final tryAgain = ToneButton(
          label: 'Try again',
          kind: ToneButtonKind.secondary,
          height: 40,
          compact: true,
          expand: true,
          onPressed: onTryAgain,
        );
        return ToneGlowCard(
          role: role,
          glowAlignment: glow,
          glowRadius: 120,
          padding: EdgeInsets.zero,
          child: Stack(
            children: [
              Positioned(
                right: wide ? 25 : 20,
                top: wide ? 18 : 24,
                child: IgnorePointer(
                  child: ToneIllustration(illustration, size: wide ? 110 : 108),
                ),
              ),
              // The drawn heights are the smallest ones: large text makes the
              // card taller instead of running into the next line.
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: height),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(20, 21, 20, wide ? 12 : 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 21),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              margin: const EdgeInsets.only(top: 4, right: 7),
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            Text(
                              'Sync stopped'.toUpperCase(),
                              style: context.toneSectionLabel.copyWith(
                                color: accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _MinHeight(
                        wide ? 24 : 48,
                        width: wide ? width - 160 : 190,
                        child: Text(
                          title,
                          maxLines: large ? 4 : (wide ? 1 : 2),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 19,
                            height: 24 / 19,
                            fontWeight: FontWeight.w600,
                            letterSpacing: wide ? -0.4 : 0,
                            color: mono.ink,
                          ),
                        ),
                      ),
                      SizedBox(height: wide ? 14 : 6),
                      _MinHeight(
                        17,
                        width: math.max(width - 190, 150),
                        child: Text(
                          body,
                          maxLines: large ? 3 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 13,
                            height: 17 / 13,
                            color: mono.muted,
                          ),
                        ),
                      ),
                      SizedBox(height: wide ? 7 : 9),
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 250, child: primary),
                            const SizedBox(width: 10),
                            SizedBox(width: 120, child: tryAgain),
                          ],
                        )
                      else ...[
                        primary,
                        const SizedBox(height: 6),
                        tryAgain,
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A fixed-width line of the card that may grow past its drawn height.
class _MinHeight extends StatelessWidget {
  const _MinHeight(this.height, {required this.width, required this.child});

  final double height;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      minWidth: width,
      maxWidth: width,
      minHeight: height,
    ),
    child: child,
  );
}
