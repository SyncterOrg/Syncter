import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:syncter/src/core/theme/app_theme.dart';

/// Static design previews for the first-run modernisation.
///
///   /?screen=quiet   single column, no cards (recommended)
///   /?screen=doors   two large choices
///   /?screen=setup   simplified local-backup form
///   /?screen=cloud   calm provider picker
void main() {
  final screen = Uri.base.queryParameters['screen'] ?? 'doors';
  // ignore: riverpod_lint/missing_provider_scope, it has no providers.
  runApp(DesignPreviewApp(screen: screen));
}

class DesignPreviewApp extends StatelessWidget {
  const DesignPreviewApp({super.key, required this.screen});

  final String screen;

  @override
  Widget build(BuildContext context) {
    final theme = AppThemeBuilder.build(
      preset: AppThemeCatalog.resolve(AppThemePresetId.syncterMono),
      brightness: Brightness.dark,
    );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Scaffold(
        backgroundColor: theme.colorScheme.surface,
        body: switch (screen) {
          'doors' => const _DoorsScreen(),
          'setup' => const _SetupScreen(),
          'cloud' => const _CloudScreen(),
          _ => const _QuietScreen(),
        },
      ),
    );
  }
}

// ── Icons ────────────────────────────────────────────────────────────────────

class _Brand extends StatelessWidget {
  const _Brand(this.asset, {this.size = 20});

  final String asset;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/providers/$asset.svg',
    width: size,
    height: size,
  );
}

class _ColorGlyph extends StatelessWidget {
  const _ColorGlyph(this.name, {this.size = 22});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/ui-color/$name.svg',
    width: size,
    height: size,
  );
}

class _Glyph extends StatelessWidget {
  const _Glyph(this.name, {required this.color, this.size = 18});

  final String name;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/ui/$name.svg',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset(
          'assets/brand/syncter-logo.svg',
          width: 18,
          height: 18,
        ),
        const SizedBox(width: 9),
        Text('SYNCTER', style: ink.mono(10)),
      ],
    );
  }
}

// ── Tokens ───────────────────────────────────────────────────────────────────

class _Ink {
  const _Ink(this.context);

  final BuildContext context;

  ColorScheme get cs => Theme.of(context).colorScheme;
  Color get strong => cs.onSurface;
  Color get muted => cs.onSurface.withValues(alpha: 0.60);
  Color get faint => cs.onSurface.withValues(alpha: 0.38);
  Color get hair => cs.onSurface.withValues(alpha: 0.09);
  Color get canvas => cs.surface;

  TextStyle display(
    double size, {
    double height = 1.08,
    double tracking = -1.5,
  }) => TextStyle(
    fontFamily: 'Inter',
    fontSize: size,
    height: height,
    fontWeight: FontWeight.w600,
    letterSpacing: tracking,
    color: strong,
  );

  TextStyle title(double size) => TextStyle(
    fontFamily: 'Inter',
    fontSize: size,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.35,
    color: strong,
  );

  TextStyle body(double size) => TextStyle(
    fontFamily: 'Inter',
    fontSize: size,
    height: 1.45,
    fontWeight: FontWeight.w400,
    color: muted,
  );

  TextStyle label(double size) => TextStyle(
    fontFamily: 'Inter',
    fontSize: size,
    height: 1.3,
    fontWeight: FontWeight.w500,
    color: muted,
  );

  TextStyle link(double size) => TextStyle(
    fontFamily: 'Inter',
    fontSize: size,
    fontWeight: FontWeight.w500,
    color: strong.withValues(alpha: 0.78),
  );

  TextStyle mono(double size) => TextStyle(
    fontFamily: 'JetBrains Mono',
    fontSize: size,
    letterSpacing: 2.4,
    fontWeight: FontWeight.w500,
    color: strong.withValues(alpha: 0.58),
  );
}

// ── Shared chrome ────────────────────────────────────────────────────────────

class _BackRow extends StatelessWidget {
  const _BackRow();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Glyph('arrow-left', size: 16, color: ink.faint),
        const SizedBox(width: 8),
        Text('Back', style: ink.label(13)),
      ],
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return Container(
      height: 50,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: ink.strong,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: ink.canvas,
        ),
      ),
    );
  }
}

class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) =>
      Container(height: 1, color: _Ink(context).hair);
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child, this.maxWidth = 560, this.vertical = 64});

  final Widget child;
  final double maxWidth;
  final double vertical;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 700;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 0 : 24,
              vertical: wide ? vertical : 32,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

Widget _gap(double value) => SizedBox(height: value);

// ── 1. Quiet (recommended) ───────────────────────────────────────────────────

class _QuietScreen extends StatelessWidget {
  const _QuietScreen();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    final wide = MediaQuery.sizeOf(context).width > 700;
    return _Frame(
      vertical: 72,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Wordmark(),
          _gap(wide ? 84 : 52),
          Text(
            'Your files.\nYour storage.',
            style: ink.display(wide ? 44 : 38),
          ),
          _gap(18),
          Text('Encrypted backups on storage you choose.', style: ink.body(15)),
          _gap(56),
          const _Hairline(),
          const _QuietChoice(
            icon: 'laptop',
            title: 'This Mac',
            subtitle: 'A folder on this device',
          ),
          const _Hairline(),
          const _QuietChoice(
            icon: 'cloud',
            title: 'Cloud storage',
            subtitle: 'Google Drive, OneDrive, Dropbox',
          ),
          const _Hairline(),
          _gap(44),
          Text('Connect an existing backup', style: ink.link(13)),
        ],
      ),
    );
  }
}

class _QuietChoice extends StatelessWidget {
  const _QuietChoice({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final String icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return InkWell(
      onTap: () {},
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 21),
        child: Row(
          children: [
            _ColorGlyph(icon, size: 24),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: ink.title(16.5)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: ink.body(13)),
                ],
              ),
            ),
            _Glyph('arrow-right', size: 15, color: ink.faint),
          ],
        ),
      ),
    );
  }
}

// ── 2. Two doors ─────────────────────────────────────────────────────────────

class _DoorsScreen extends StatelessWidget {
  const _DoorsScreen();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    final wide = MediaQuery.sizeOf(context).width > 760;
    return _Frame(
      maxWidth: 880,
      vertical: 72,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Wordmark(),
          _gap(wide ? 76 : 52),
          Text(
            'Set up your first backup.',
            style: ink.display(wide ? 32 : 27, height: 1.16),
          ),
          _gap(10),
          Text('Choose where it lives.', style: ink.body(14)),
          _gap(40),
          if (wide)
            const Row(
              children: [
                Expanded(
                  child: _Door(
                    icon: 'laptop',
                    title: 'This Mac',
                    description: 'A folder on this device.',
                    action: 'Set up',
                  ),
                ),
                SizedBox(width: 14),
                Expanded(
                  child: _Door(
                    icon: 'cloud',
                    title: 'Cloud storage',
                    description: 'Drive, OneDrive, Dropbox, S3.',
                    action: 'Connect',
                  ),
                ),
              ],
            )
          else
            const Column(
              children: [
                _Door(
                  icon: 'laptop',
                  title: 'This Mac',
                  description: 'A folder on this device.',
                  action: 'Set up',
                ),
                SizedBox(height: 12),
                _Door(
                  icon: 'cloud',
                  title: 'Cloud storage',
                  description: 'Drive, OneDrive, Dropbox, S3.',
                  action: 'Connect',
                ),
              ],
            ),
          _gap(36),
          Text('Connect an existing backup', style: ink.link(13)),
        ],
      ),
    );
  }
}

class _Door extends StatelessWidget {
  const _Door({
    required this.icon,
    required this.title,
    required this.description,
    required this.action,
  });

  final String icon;
  final String title;
  final String description;
  final String action;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return Container(
      height: 200,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        border: Border.all(color: ink.hair),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ColorGlyph(icon, size: 40),
          const SizedBox(height: 20),
          Text(title, style: ink.title(18)),
          const SizedBox(height: 7),
          Text(description, style: ink.body(13)),
          const SizedBox(height: 20),
          Row(
            children: [
              Text(
                action,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ink.strong,
                ),
              ),
              const SizedBox(width: 7),
              _Glyph('arrow-right', size: 14, color: ink.muted),
            ],
          ),
        ],
      ),
    );
  }
}

// ── 3. Simplified setup form ─────────────────────────────────────────────────

class _SetupScreen extends StatelessWidget {
  const _SetupScreen();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    final wide = MediaQuery.sizeOf(context).width > 700;
    return _Frame(
      maxWidth: 500,
      vertical: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _BackRow(),
          _gap(wide ? 44 : 32),
          Text(
            'Back up this device',
            style: ink.display(wide ? 30 : 26, height: 1.16),
          ),
          _gap(10),
          Text(
            'Choose a folder. Everything is encrypted.',
            style: ink.body(14),
          ),
          _gap(36),
          const _FieldLabel('Backup folder'),
          const SizedBox(height: 8),
          _FolderField(),
          _gap(24),
          const _FieldLabel('Password'),
          const SizedBox(height: 8),
          const _SecretField(),
          const SizedBox(height: 8),
          Text(
            "You can't recover it without this.",
            style: ink.label(11.5).copyWith(color: ink.faint),
          ),
          _gap(20),
          const _FieldLabel('Confirm password'),
          const SizedBox(height: 8),
          const _SecretField(),
          _gap(30),
          const _PrimaryButton('Continue'),
          _gap(18),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Advanced options', style: ink.label(13)),
              const SizedBox(width: 3),
              _Glyph('chevron-down', size: 14, color: ink.faint),
            ],
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: _Ink(context).label(12.5));
}

class _FolderField extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        border: Border.all(color: ink.hair),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          _Glyph('folder', size: 17, color: ink.faint),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              '~/Backups',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: ink.strong.withValues(alpha: 0.85),
              ),
            ),
          ),
          Text('Choose', style: ink.link(13)),
        ],
      ),
    );
  }
}

class _SecretField extends StatelessWidget {
  const _SecretField();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        border: Border.all(color: ink.hair),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '••••••••••••••',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13,
                letterSpacing: 2.2,
                color: ink.strong.withValues(alpha: 0.55),
              ),
            ),
          ),
          _Glyph('eye', size: 16, color: ink.faint),
        ],
      ),
    );
  }
}

// ── 4. Calm provider picker ──────────────────────────────────────────────────

class _CloudScreen extends StatelessWidget {
  const _CloudScreen();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    final wide = MediaQuery.sizeOf(context).width > 700;
    return _Frame(
      maxWidth: 500,
      vertical: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _BackRow(),
          _gap(wide ? 44 : 32),
          Text(
            'Use cloud storage',
            style: ink.display(wide ? 30 : 26, height: 1.16),
          ),
          _gap(10),
          Text('Connect a provider you already use.', style: ink.body(14)),
          _gap(32),
          Text('Cloud', style: ink.label(12).copyWith(color: ink.faint)),
          const SizedBox(height: 4),
          const _ProviderRow(brand: 'google-drive', title: 'Google Drive'),
          const _ProviderRow(
            brand: 'onedrive',
            title: 'OneDrive',
            logoSize: 23,
          ),
          const _ProviderRow(brand: 'dropbox', title: 'Dropbox'),
          _gap(26),
          Text('Other', style: ink.label(12).copyWith(color: ink.faint)),
          const SizedBox(height: 4),
          const _ProviderRow(brand: 's3', title: 'S3 compatible'),
          const _ProviderRow(colorGlyph: 'server', title: 'SFTP'),
          const _ProviderRow(colorGlyph: 'share', title: 'SMB'),
          const _ProviderRow(colorGlyph: 'globe', title: 'WebDAV'),
          _gap(30),
          Text('Back up on this device instead', style: ink.link(13)),
        ],
      ),
    );
  }
}

class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    this.brand,
    this.colorGlyph,
    required this.title,
    this.logoSize = 20,
  });

  final String? brand;
  final String? colorGlyph;
  final String title;
  final double logoSize;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink(context);
    return Container(
      height: 56,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ink.hair)),
      ),
      child: Row(
        children: [
          if (brand != null)
            SizedBox(
              width: 26,
              child: Center(child: _Brand(brand!, size: logoSize)),
            )
          else
            SizedBox(
              width: 26,
              child: Center(child: _ColorGlyph(colorGlyph!, size: 21)),
            ),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: ink.title(15))),
          _Glyph('chevron-right', size: 15, color: ink.faint),
        ],
      ),
    );
  }
}
