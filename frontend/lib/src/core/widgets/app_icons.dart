import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Role icons carry colour because recognition matters. They are the only
/// colour in the interface besides official provider marks.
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
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/providers/$brand.svg',
    width: size,
    height: size,
    colorFilter: color == null
        ? null
        : ColorFilter.mode(color!, BlendMode.srcIn),
  );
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
