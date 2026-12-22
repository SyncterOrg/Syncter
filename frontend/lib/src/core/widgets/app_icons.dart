import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_theme.dart';

/// Role icons carry colour because recognition matters. They are the only
/// colour in the interface besides official provider marks; the ui-color
/// assets use the same role gradients as the Screen tone tokens.
enum QuietRole {
  device('laptop'),
  cloud('cloud'),
  sftp('server'),
  smb('share'),
  webdav('globe');

  const QuietRole(this.asset);

  final String asset;
}

class RoleIcon extends StatelessWidget {
  const RoleIcon(this.role, {super.key, this.size = 22});

  final QuietRole role;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/ui-color/${role.asset}.svg',
    width: size,
    height: size,
  );
}

/// Official provider marks. Never recolour these.
class ProviderBrand extends StatelessWidget {
  const ProviderBrand(this.brand, {super.key, this.size = 20, this.color});

  /// File name in `assets/icons/providers/` without `.svg`.
  final String brand;
  final double size;

  /// Only for monochrome marks (Cloudflare, Backblaze). Official colour logos
  /// must stay untouched.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // Repository type 's3' uses the official Amazon S3 mark in the bundle;
    // older sheets still pass the short key.
    final asset = brand == 's3' ? 'amazon-s3' : brand;
    return SvgPicture.asset(
      'assets/icons/providers/$asset.svg',
      width: size,
      height: size,
      colorFilter: color == null
          ? null
          : ColorFilter.mode(color!, BlendMode.srcIn),
    );
  }
}

/// Monochrome chrome icons (Lucide). Tinted at the use site.
class QuietGlyph extends StatelessWidget {
  const QuietGlyph(this.name, {super.key, this.size = 16, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/ui/$name.svg',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(
      color ?? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
      BlendMode.srcIn,
    ),
  );
}

/// Lucide glyph that drops in for [Icon]: size, colour and opacity come from
/// the ambient [IconTheme] (so IconButton disabled/hover states still apply)
/// unless given explicitly.
class QuietIcon extends StatelessWidget {
  const QuietIcon(
    this.name, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final String name;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    final base = color ?? theme.color ?? context.mono.ink;
    final tint = base.withValues(alpha: base.a * (theme.opacity ?? 1));
    // Like Flutter's Icon: a fixed box with the glyph centred, so a parent
    // that forces a larger size (e.g. InputDecoration.prefixIcon, min 48)
    // pads around the glyph instead of scaling it up.
    final glyph = SizedBox(
      width: side,
      height: side,
      child: Center(
        child: SvgPicture.asset(
          'assets/icons/ui/$name.svg',
          width: side,
          height: side,
          colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
        ),
      ),
    );
    return semanticLabel == null
        ? ExcludeSemantics(child: glyph)
        : Semantics(
            label: semanticLabel,
            child: ExcludeSemantics(child: glyph),
          );
  }
}
