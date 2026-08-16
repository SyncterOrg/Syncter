import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform_detection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/presentation/dashboard_screen.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../application/oauth_controller.dart';
import 'brand_icons.dart';

// ── Root screen ───────────────────────────────────────────────────────────────

class SetupScreen extends ConsumerStatefulWidget {
  final RepositoryConfig? reconnectRepository;
  final String? reconnectPassword;

  const SetupScreen({
    super.key,
    this.reconnectRepository,
    this.reconnectPassword,
  });

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  bool _handledOAuthCompletion = false;
  bool _startedReconnect = false;

  @override
  void initState() {
    super.initState();
    final reconnectRepository = widget.reconnectRepository;
    if (reconnectRepository == null) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _startedReconnect) {
        return;
      }
      _startedReconnect = true;
      unawaited(
        ref
            .read(oAuthControllerProvider.notifier)
            .startReconnect(
              repository: reconnectRepository,
              password:
                  widget.reconnectPassword ?? reconnectRepository.password,
            ),
      );
    });
  }

  Future<void> _showManualSetupSheet({
    required bool isCreate,
    String? presetBackend,
  }) async {
    final hostNavigator = Navigator.of(context);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return _ManualSetupSheet(
          isCreate: isCreate,
          presetBackend: presetBackend,
          ref: ref,
          onDone: () => Navigator.of(sheetContext).pop(),
          onCompleted: () async {
            Navigator.of(sheetContext).pop();
            if (!mounted) {
              return;
            }
            hostNavigator.pushReplacement(
              MaterialPageRoute(builder: (_) => const DashboardScreen()),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    ref.listen<AsyncValue<OAuthProgressState>>(oAuthControllerProvider, (
      previous,
      next,
    ) {
      final step = next.value?.step ?? OAuthStep.idle;

      if (step != OAuthStep.done) {
        _handledOAuthCompletion = false;
        return;
      }
      if (_handledOAuthCompletion) {
        return;
      }
      _handledOAuthCompletion = true;
      final navigator = Navigator.of(context, rootNavigator: true);

      Future.delayed(
        reduceMotion ? Duration.zero : const Duration(milliseconds: 700),
        () {
          if (!mounted) {
            return;
          }
          ref.read(oAuthControllerProvider.notifier).cancel();
          final reconnectRepository = widget.reconnectRepository;
          if (reconnectRepository != null) {
            final repositoryConfigService = ref.read(
              repositoryConfigServiceProvider,
            );
            Future<void>(() async {
              final updated =
                  await repositoryConfigService.getRepository(
                    reconnectRepository.id,
                  ) ??
                  reconnectRepository;
              if (!mounted) {
                return;
              }
              navigator.pop(updated);
            });
            return;
          }
          navigator.pushReplacement(
            MaterialPageRoute(builder: (_) => const DashboardScreen()),
          );
        },
      );
    });

    final AsyncValue<OAuthProgressState> oauthState = ref.watch(
      oAuthControllerProvider,
    );
    final OAuthProgressState status =
        oauthState.value ?? const OAuthProgressState.idle();
    final step = status.step;
    final modalActive = step != OAuthStep.idle || oauthState.hasError;

    return Scaffold(
      body: Stack(
        children: [
          ModalBackground(modalActive: modalActive, child: _buildBody(context)),
          if (modalActive)
            AccessibleModal(
              label: 'Cloud connection setup',
              child: _OAuthOverlay(status: status, error: oauthState.error),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mediaQuery = MediaQuery.of(context);
    final reduceMotion = mediaQuery.disableAnimations;

    return CustomScrollView(
      slivers: [
        // ── Hero (mobile/web only) ────────────────────────────────────────
        if (!isDesktopPlatform())
          SliverAppBar(
            expandedHeight: mediaQuery.textScaler.scale(160).clamp(160, 240),
            pinned: true,
            backgroundColor: cs.surface,
            surfaceTintColor: Colors.transparent,
            flexibleSpace: FlexibleSpaceBar(
              background: _HeroHeader(),
              collapseMode: reduceMotion
                  ? CollapseMode.none
                  : CollapseMode.parallax,
            ),
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(
                    Icons.backup_rounded,
                    color: cs.onSurface,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Syncter',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ],
            ),
          )
        else
          // On desktop, show a subtle inline header instead.
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
              child: _DesktopSetupHeader(),
            ),
          ),

        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
            child: _QuickConnectPanel(
              oauthCards: [
                _ProviderGridCard(
                  brandIcon: const GoogleDriveIcon(size: 28),
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'Google Drive',
                  subtitle: 'Browser sign-in with folder picker.',
                  badgeLabel: 'OAuth',
                  ctaLabel: 'Sign in',
                  onConnect: () => _showProviderSheet(context, ref, 'google'),
                ),
                _ProviderGridCard(
                  brandIcon: const OneDriveIcon(size: 28),
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'Microsoft OneDrive',
                  subtitle: 'Microsoft account auth and folder selection.',
                  badgeLabel: 'OAuth',
                  ctaLabel: 'Sign in',
                  onConnect: () => _showProviderSheet(context, ref, 'onedrive'),
                ),
                _ProviderGridCard(
                  icon: Icons.inventory_2_rounded,
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'Dropbox',
                  subtitle: 'Dropbox OAuth with guided folder setup.',
                  badgeLabel: 'OAuth',
                  ctaLabel: 'Sign in',
                  onConnect: () => _showProviderSheet(context, ref, 'dropbox'),
                ),
              ],
              objectStorageCards: [
                _ProviderGridCard(
                  icon: Icons.storage_rounded,
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'Cloudflare R2',
                  subtitle: 'Guided bucket flow using your Cloudflare token.',
                  badgeLabel: 'Guided',
                  ctaLabel: 'Open flow',
                  onConnect: () =>
                      _showProviderSheet(context, ref, 'cloudflare'),
                ),
                _ProviderGridCard(
                  icon: Icons.cloud_outlined,
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'Backblaze B2',
                  subtitle: 'Pre-fills the manual form for B2 credentials.',
                  badgeLabel: 'Keys',
                  ctaLabel: 'Open form',
                  onConnect: () => _showManualSetupSheet(
                    isCreate: false,
                    presetBackend: 'b2',
                  ),
                ),
                _ProviderGridCard(
                  icon: Icons.dns_outlined,
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'S3 Compatible',
                  subtitle: 'Use AWS S3 or any compatible object endpoint.',
                  badgeLabel: 'Keys',
                  ctaLabel: 'Open form',
                  onConnect: () => _showManualSetupSheet(
                    isCreate: false,
                    presetBackend: 's3',
                  ),
                ),
              ],
              selfHostedCards: [
                _ProviderGridCard(
                  icon: Icons.computer_rounded,
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'SFTP',
                  subtitle:
                      'Jump straight into the SSH-backed repository form.',
                  badgeLabel: 'Manual',
                  ctaLabel: 'Open form',
                  onConnect: () => _showManualSetupSheet(
                    isCreate: false,
                    presetBackend: 'sftp',
                  ),
                ),
                _ProviderGridCard(
                  icon: Icons.lan_rounded,
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'SMB / CIFS',
                  subtitle: 'Connect directly to a network share repository.',
                  badgeLabel: 'Manual',
                  ctaLabel: 'Open form',
                  onConnect: () => _showManualSetupSheet(
                    isCreate: false,
                    presetBackend: 'smb',
                  ),
                ),
                _ProviderGridCard(
                  icon: Icons.web_rounded,
                  iconColor: const Color(0xFFFFFFFF),
                  gradientColors: const [Color(0xFF0E0E0E), Color(0xFF000000)],
                  title: 'WebDAV',
                  subtitle: 'Use Nextcloud, SharePoint, or a generic endpoint.',
                  badgeLabel: 'Manual',
                  ctaLabel: 'Open form',
                  onConnect: () => _showManualSetupSheet(
                    isCreate: false,
                    presetBackend: 'webdav',
                  ),
                ),
              ],
            ),
          ),
        ),

        // ── Manual setup ───────────────────────────────────────────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 14),
            child: _SectionLabel(
              icon: Icons.tune_rounded,
              label: 'Manual Setup',
              description: RepositoryCapabilities
                  .localRepositoryCreationSupport
                  .supportedBackendsSummary,
            ),
          ),
        ),
        if (!RepositoryCapabilities.canCreateLocalRepository)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: _InlineSetupNotice(
                message: RepositoryCapabilities
                    .localRepositoryCreationSupport
                    .unavailableReason!,
              ),
            ),
          ),

        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _ManualSetupLauncherPanel(
              onCreate: () => _showManualSetupSheet(isCreate: true),
              onConnect: () => _showManualSetupSheet(isCreate: false),
            ),
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: 48)),
      ],
    );
  }
}

// ── Hero header (mobile/web) ─────────────────────────────────────────────────

class _HeroHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      color: cs.surfaceContainer,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.backup_rounded,
                  color: cs.onPrimary,
                  size: 30,
                ),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    'Syncter',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.4,
                    ),
                  ),
                  Text(
                    'Encrypted backups, anywhere',
                    style: TextStyle(
                      color: cs.onSurface.withValues(alpha: 0.55),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Desktop inline header (subtle glow, no heavy gradient) ────────────────────

class _DesktopSetupHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(appTheme.cardRadius + 2),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: appTheme.borderOpacity),
        ),
      ),
      child: Stack(
        children: [
          // Subtle radial glow (same pattern as _ProviderGridCard)
          Positioned(
            top: -28,
            right: -20,
            child: IgnorePointer(
              child: Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      cs.primary.withValues(alpha: 0.15),
                      cs.primary.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: cs.primary.withValues(alpha: 0.20)),
                ),
                child: Icon(Icons.backup_rounded, color: cs.primary, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SYNCTER',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.08 * 20, // +8% tracking
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Encrypted backups, anywhere',
                      style: TextStyle(
                        color: cs.onSurface.withValues(
                          alpha: appTheme.mutedMedium,
                        ),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Section label ─────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;

  const _SectionLabel({
    required this.icon,
    required this.label,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: appTheme.iconContainerOpacity),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 15, color: cs.primary),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            Text(
              description,
              style: TextStyle(
                color: cs.onSurface.withValues(alpha: 0.5),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ── Quick connect panel ───────────────────────────────────────────────────────

class _QuickConnectPanel extends StatelessWidget {
  final List<Widget> oauthCards;
  final List<Widget> objectStorageCards;
  final List<Widget> selfHostedCards;

  const _QuickConnectPanel({
    required this.oauthCards,
    required this.objectStorageCards,
    required this.selfHostedCards,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(
          icon: Icons.bolt_rounded,
          label: 'Quick Connect',
          description: 'Pick a provider and land in the right flow immediately',
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(appTheme.cardRadius + 4),
            border: Border.all(
              color: cs.outlineVariant.withValues(
                alpha: appTheme.borderOpacity,
              ),
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                cs.primary.withValues(alpha: 0.12),
                cs.surfaceContainerLow,
              ],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Guided cloud setup without the clutter.',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'OAuth providers open browser sign-in. Infrastructure backends jump straight to a pre-filled manual form below.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: cs.onSurface.withValues(alpha: 0.7),
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: const [
                  _QuickConnectTag(
                    icon: Icons.login_rounded,
                    label: 'OAuth sign-in',
                  ),
                  _QuickConnectTag(
                    icon: Icons.key_rounded,
                    label: 'API-key flows',
                  ),
                  _QuickConnectTag(
                    icon: Icons.router_rounded,
                    label: 'Self-hosted endpoints',
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _QuickConnectGroup(
          icon: Icons.cloud_done_rounded,
          title: 'Cloud Accounts',
          description:
              'Google Drive, OneDrive, and Dropbox with folder pickers.',
          children: oauthCards,
        ),
        const SizedBox(height: 12),
        _QuickConnectGroup(
          icon: Icons.storage_rounded,
          title: 'Object Storage',
          description:
              'R2 guided setup plus direct B2 and S3-compatible forms.',
          children: objectStorageCards,
        ),
        const SizedBox(height: 12),
        _QuickConnectGroup(
          icon: Icons.apartment_rounded,
          title: 'Self-Hosted Endpoints',
          description: 'Open the exact manual flow for SFTP, SMB, or WebDAV.',
          children: selfHostedCards,
        ),
      ],
    );
  }
}

class _QuickConnectTag extends StatelessWidget {
  final IconData icon;
  final String label;

  const _QuickConnectTag({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: cs.primary),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickConnectGroup extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final List<Widget> children;

  const _QuickConnectGroup({
    required this.icon,
    required this.title,
    required this.description,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(appTheme.cardRadius + 2),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: appTheme.borderOpacity),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 18, color: cs.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: cs.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 12.0;
              final columnCount = constraints.maxWidth >= 760 ? 2 : 1;
              final cardWidth = columnCount == 1
                  ? constraints.maxWidth
                  : (constraints.maxWidth - spacing) / 2;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final child in children)
                    SizedBox(width: cardWidth, child: child),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

// ── Provider grid card ────────────────────────────────────────────────────────

class _ProviderGridCard extends StatelessWidget {
  final IconData? icon;
  final Widget? brandIcon;
  final Color iconColor;
  final List<Color> gradientColors;
  final String title;
  final String subtitle;
  final String badgeLabel;
  final String ctaLabel;
  final VoidCallback onConnect;

  const _ProviderGridCard({
    this.icon,
    this.brandIcon,
    required this.iconColor,
    required this.gradientColors,
    required this.title,
    required this.subtitle,
    required this.badgeLabel,
    this.ctaLabel = 'Continue',
    required this.onConnect,
  }) : assert(
         icon != null || brandIcon != null,
         'Either icon or brandIcon must be provided',
       );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(appTheme.cardRadius - 2),
      child: InkWell(
        onTap: onConnect,
        borderRadius: BorderRadius.circular(appTheme.cardRadius - 2),
        child: Ink(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(appTheme.cardRadius - 2),
            border: Border.all(
              color: cs.outlineVariant.withValues(
                alpha: appTheme.borderOpacity,
              ),
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                top: -28,
                right: -20,
                child: IgnorePointer(
                  child: Container(
                    width: 110,
                    height: 110,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          gradientColors.first.withValues(alpha: 0.22),
                          gradientColors.last.withValues(alpha: 0.02),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                left: 16,
                right: 16,
                child: Container(
                  height: 3,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: LinearGradient(colors: gradientColors),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                gradientColors.first.withValues(alpha: 0.22),
                                gradientColors.last.withValues(alpha: 0.10),
                              ],
                            ),
                            border: Border.all(
                              color: iconColor.withValues(alpha: 0.24),
                            ),
                          ),
                          child: Center(
                            child:
                                brandIcon ??
                                Icon(icon, color: iconColor, size: 22),
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surface.withValues(alpha: 0.82),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: cs.outlineVariant),
                          ),
                          child: Text(
                            badgeLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface.withValues(alpha: 0.72),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: cs.onSurface.withValues(alpha: 0.64),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: iconColor.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            ctaLabel,
                            style: TextStyle(
                              color: iconColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: cs.onSurface.withValues(alpha: 0.42),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Manual setup launcher ─────────────────────────────────────────────────────

class _ManualSetupLauncherPanel extends StatelessWidget {
  final VoidCallback onCreate;
  final VoidCallback onConnect;

  const _ManualSetupLauncherPanel({
    required this.onCreate,
    required this.onConnect,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(appTheme.cardRadius + 4),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: appTheme.borderOpacity),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.tune_rounded, size: 18, color: cs.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Guided Manual Setup',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Open a focused sheet for create or connect flows without crowding the setup page.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: cs.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 12.0;
              final stacked = constraints.maxWidth < 560;
              final itemWidth = stacked
                  ? constraints.maxWidth
                  : (constraints.maxWidth - spacing) / 2;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  SizedBox(
                    width: itemWidth,
                    child: _ModeCard(
                      icon: Icons.add_circle_rounded,
                      iconColor: cs.primary,
                      title: 'Create New',
                      subtitle: 'Open the guided repository creation sheet.',
                      isSelected: false,
                      onTap: onCreate,
                    ),
                  ),
                  SizedBox(
                    width: itemWidth,
                    child: _ModeCard(
                      icon: Icons.link_rounded,
                      iconColor: cs.primary,
                      title: 'Connect Existing',
                      subtitle: 'Enter remote credentials in the guided flow.',
                      isSelected: false,
                      onTap: onConnect,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, size: 16, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Backend coverage is unchanged: local path, S3, B2, SFTP, SMB, and WebDAV still use the same repository creation and connection logic.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: cs.onSurface.withValues(alpha: 0.72),
                    ),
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

class _ManualSetupSheet extends StatelessWidget {
  final bool isCreate;
  final String? presetBackend;
  final WidgetRef ref;
  final VoidCallback onDone;
  final Future<void> Function() onCompleted;

  const _ManualSetupSheet({
    required this.isCreate,
    required this.presetBackend,
    required this.ref,
    required this.onDone,
    required this.onCompleted,
  });

  String _backendLabel(String backend) {
    return switch (backend) {
      'local' => 'Local filesystem',
      's3' => 'S3-compatible storage',
      'b2' => 'Backblaze B2',
      'sftp' => 'SFTP',
      'smb' => 'SMB / CIFS',
      'webdav' => 'WebDAV',
      _ => backend,
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final title = isCreate ? 'Create Repository' : 'Connect Repository';
    final subtitle = presetBackend == null
        ? 'Step through backend selection, endpoint details, and encryption in one focused flow.'
        : 'Starting from ${_backendLabel(presetBackend!)}. You can still switch backend before submitting.';

    return AnimatedPadding(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: FractionallySizedBox(
        heightFactor: 0.92,
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(appTheme.cardRadius + 8),
            border: Border.all(
              color: cs.outlineVariant.withValues(
                alpha: appTheme.borderOpacity,
              ),
            ),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(
                            isCreate
                                ? Icons.rocket_launch_rounded
                                : Icons.link_rounded,
                            size: 20,
                            color: cs.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                subtitle,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.45,
                                  color: cs.onSurface.withValues(alpha: 0.68),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close setup',
                          onPressed: onDone,
                          icon: const Icon(Icons.close_rounded),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: const [
                        _ManualStepPill(
                          step: '1',
                          label: 'Backend',
                          icon: Icons.storage_rounded,
                        ),
                        _ManualStepPill(
                          step: '2',
                          label: 'Endpoint',
                          icon: Icons.route_rounded,
                        ),
                        _ManualStepPill(
                          step: '3',
                          label: 'Security',
                          icon: Icons.lock_rounded,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                  child: _ManualForm(
                    isCreate: isCreate,
                    presetBackend: presetBackend,
                    ref: ref,
                    onDone: onDone,
                    onCompleted: onCompleted,
                    showHeader: false,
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

class _ManualStepPill extends StatelessWidget {
  final String step;
  final String label;
  final IconData icon;

  const _ManualStepPill({
    required this.step,
    required this.label,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: cs.primary,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                step,
                style: TextStyle(
                  color: cs.onPrimary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Icon(icon, size: 14, color: cs.primary),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Mode card ─────────────────────────────────────────────────────────────────

class _ModeCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  const _ModeCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Semantics(
      button: true,
      selected: isSelected,
      label: '$title. $subtitle',
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected
                ? iconColor
                : cs.outlineVariant.withValues(alpha: appTheme.borderOpacity),
            width: isSelected ? 2 : 1,
          ),
          color: isSelected
              ? iconColor.withValues(alpha: 0.08)
              : cs.surfaceContainer,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: iconColor.withValues(
                        alpha: appTheme.iconContainerOpacity,
                      ),
                      borderRadius: BorderRadius.circular(
                        appTheme.iconContainerRadius - 8,
                      ),
                    ),
                    child: Icon(icon, color: iconColor, size: 22),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: cs.onSurface.withValues(alpha: appTheme.mutedLow),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Manual form ───────────────────────────────────────────────────────────────

class _ManualForm extends StatefulWidget {
  final bool isCreate;
  final String? presetBackend;
  final WidgetRef ref;
  final VoidCallback onDone;
  final Future<void> Function()? onCompleted;
  final bool showHeader;

  const _ManualForm({
    required this.isCreate,
    this.presetBackend,
    required this.ref,
    required this.onDone,
    this.onCompleted,
    this.showHeader = true,
  });

  @override
  State<_ManualForm> createState() => _ManualFormState();
}

class _ManualFormState extends State<_ManualForm> {
  final _pathCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  final _remoteCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _backendPasswordCtrl = TextEditingController();
  final _domainCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  String _repoType =
      RepositoryCapabilities.localRepositoryCreationSupport.isAvailable
      ? 'local'
      : 's3';
  String _webdavVendor = 'other';
  bool _isLoading = false;
  bool _obscurePwd = true;
  bool _obscureConfirmPwd = true;
  bool _obscureBackendPwd = true;
  bool _rememberPassword = true;

  @override
  void initState() {
    super.initState();
    final presetBackend = widget.presetBackend;
    if (presetBackend != null && presetBackend.isNotEmpty) {
      _repoType = presetBackend;
      _applyRepoTypeDefaults(presetBackend);
    }
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    _remoteCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _backendPasswordCtrl.dispose();
    _domainCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _setRepoType(String value) {
    setState(() {
      _repoType = value;
      _applyRepoTypeDefaults(value);
    });
  }

  void _applyRepoTypeDefaults(String value) {
    if (value == 'sftp' && _portCtrl.text.trim().isEmpty) {
      _portCtrl.text = '22';
    } else if (value == 'smb' && _portCtrl.text.trim().isEmpty) {
      _portCtrl.text = '445';
    }

    if (value != 'webdav') {
      _webdavVendor = 'other';
    }

    if (value != 'local' && _remoteCtrl.text.trim().isEmpty) {
      _remoteCtrl.text = switch (value) {
        'b2' => 'b2remote',
        'sftp' => 'sftpremote',
        'smb' => 'smbremote',
        'webdav' => 'webdavremote',
        _ => 's3remote',
      };
    }
  }

  String _repoTypeLabel(String repoType) {
    return switch (repoType) {
      'local' => 'Local filesystem',
      's3' => 'S3-compatible storage',
      'b2' => 'Backblaze B2',
      'sftp' => 'SFTP',
      'smb' => 'SMB / CIFS',
      'webdav' => 'WebDAV',
      _ => repoType,
    };
  }

  String get _pathLabel {
    if (_repoType == 'local') return 'Local Path';
    if (_repoType == 'sftp') return 'Remote Path';
    if (_repoType == 'smb') return 'Share / Path';
    if (_repoType == 'webdav') return 'Remote Folder';
    return 'Bucket / Path';
  }

  String get _pathHint {
    if (_repoType == 'local') return '/home/user/backups';
    if (_repoType == 'sftp') return '/srv/backups/restic';
    if (_repoType == 'smb') return 'teamshare/restic-backups';
    if (_repoType == 'webdav') return 'restic-backups';
    return 'mybucket/restic-backups';
  }

  String? get _pathHelper {
    if (_repoType == 'local') {
      return RepositoryCapabilities
          .localRepositoryCreationSupport
          .localPathHelper;
    }
    if (_repoType == 'sftp') {
      return 'Use an absolute path or a path relative to the SSH user\'s home directory.';
    }
    if (_repoType == 'smb') {
      return 'Start with the SMB share name, for example teamshare/restic-backups.';
    }
    if (_repoType == 'webdav') {
      return 'Folder path inside the WebDAV endpoint URL.';
    }
    if (_repoType == 's3' || _repoType == 'b2') {
      return 'Bucket name followed by an optional folder path.';
    }
    return null;
  }

  String _normalizedPort(String fallback) {
    final parsed = int.tryParse(_portCtrl.text.trim());
    return (parsed ?? int.parse(fallback)).toString();
  }

  String? _validateBackendFields() {
    if (_repoType == 'sftp' || _repoType == 'smb') {
      if (_hostCtrl.text.trim().isEmpty ||
          _userCtrl.text.trim().isEmpty ||
          _backendPasswordCtrl.text.isEmpty) {
        return _repoType == 'sftp'
            ? 'Host, username, and connection password are required for SFTP'
            : 'Host, username, and connection password are required for SMB';
      }
    }

    if (_repoType == 'webdav') {
      if (_urlCtrl.text.trim().isEmpty ||
          _userCtrl.text.trim().isEmpty ||
          _backendPasswordCtrl.text.isEmpty) {
        return 'URL, username, and connection password are required for WebDAV';
      }
    }

    return null;
  }

  Map<String, String>? _buildInlineRcloneConfig() {
    if (_repoType == 'sftp') {
      return {
        'type': 'sftp',
        'host': _hostCtrl.text.trim(),
        'user': _userCtrl.text.trim(),
        'port': _normalizedPort('22'),
        'pass': _backendPasswordCtrl.text,
        'shell_type': 'none',
        'disable_hashcheck': 'true',
      };
    }

    if (_repoType == 'smb') {
      return {
        'type': 'smb',
        'host': _hostCtrl.text.trim(),
        'user': _userCtrl.text.trim(),
        'port': _normalizedPort('445'),
        'pass': _backendPasswordCtrl.text,
        if (_domainCtrl.text.trim().isNotEmpty)
          'domain': _domainCtrl.text.trim(),
      };
    }

    if (_repoType == 'webdav') {
      return {
        'type': 'webdav',
        'url': _urlCtrl.text.trim(),
        'vendor': _webdavVendor,
        'user': _userCtrl.text.trim(),
        'pass': _backendPasswordCtrl.text,
      };
    }

    return null;
  }

  String _repositoryName(String effectiveRemote, String path) {
    final segments = path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    return segments.isNotEmpty ? segments.last : effectiveRemote;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final accentColor = cs.primary;
    final localRepositoryCreationSupport =
        RepositoryCapabilities.localRepositoryCreationSupport;
    final canCreateLocalRepository = localRepositoryCreationSupport.isAvailable;
    final backendItems = [
      if (canCreateLocalRepository)
        const DropdownMenuItem(value: 'local', child: Text('Local filesystem')),
      const DropdownMenuItem(
        value: 's3',
        child: Text('S3 / compatible object storage'),
      ),
      const DropdownMenuItem(value: 'b2', child: Text('Backblaze B2')),
      const DropdownMenuItem(value: 'sftp', child: Text('SFTP')),
      const DropdownMenuItem(value: 'smb', child: Text('SMB / CIFS')),
      const DropdownMenuItem(value: 'webdav', child: Text('WebDAV')),
    ];

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.35),
          width: 1.5,
        ),
        color: cs.surfaceContainer,
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showHeader) ...[
            Row(
              children: [
                Icon(
                  widget.isCreate
                      ? Icons.add_circle_rounded
                      : Icons.link_rounded,
                  color: accentColor,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  widget.isCreate
                      ? 'Create New Repository'
                      : 'Connect Repository',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Close manual setup',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: widget.onDone,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],

          if (widget.presetBackend != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accentColor.withValues(alpha: 0.25)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 16,
                    color: accentColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Quick Connect opened the ${_repoTypeLabel(_repoType)} flow. You can still change the backend or edit any field before continuing.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: cs.onSurface.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          DropdownButtonFormField<String>(
            initialValue: _repoType,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Storage backend',
              prefixIcon: const Icon(Icons.storage_rounded),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              filled: true,
              fillColor: cs.surface,
            ),
            items: backendItems,
            onChanged: _isLoading
                ? null
                : (value) {
                    if (value != null) {
                      _setRepoType(value);
                    }
                  },
          ),
          if (!canCreateLocalRepository) ...[
            const SizedBox(height: 10),
            _InlineSetupNotice(
              message: RepositoryCapabilities
                  .localRepositoryCreationUnavailableReason,
            ),
          ],
          const SizedBox(height: 14),

          // Remote name (non-local)
          if (_repoType != 'local') ...[
            _field(
              ctrl: _remoteCtrl,
              label: 'Rclone Remote Name',
              hint: 'e.g. myb2backup',
              icon: Icons.settings_ethernet_rounded,
            ),
            const SizedBox(height: 10),
          ],

          if (_repoType == 'sftp' || _repoType == 'smb') ...[
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _field(
                    ctrl: _hostCtrl,
                    label: _repoType == 'sftp' ? 'SSH Host' : 'SMB Host',
                    hint: 'example.com',
                    icon: Icons.router_rounded,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _field(
                    ctrl: _portCtrl,
                    label: 'Port',
                    hint: _repoType == 'sftp' ? '22' : '445',
                    icon: Icons.pin_outlined,
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _field(
                    ctrl: _userCtrl,
                    label: _repoType == 'sftp'
                        ? 'SSH Username'
                        : 'SMB Username',
                    hint: 'backup-user',
                    icon: Icons.person_outline_rounded,
                  ),
                ),
                if (_repoType == 'smb') ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: _field(
                      ctrl: _domainCtrl,
                      label: 'Domain',
                      hint: 'WORKGROUP',
                      icon: Icons.domain_rounded,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            _field(
              ctrl: _backendPasswordCtrl,
              label: 'Connection Password',
              hint: 'Password used by the remote server',
              icon: Icons.key_rounded,
              obscure: _obscureBackendPwd,
              suffixIcon: IconButton(
                tooltip: _obscureBackendPwd
                    ? 'Show backend password'
                    : 'Hide backend password',
                icon: Icon(
                  _obscureBackendPwd
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () =>
                    setState(() => _obscureBackendPwd = !_obscureBackendPwd),
              ),
              helper: _repoType == 'sftp'
                  ? 'Configured for password authentication with shell access disabled.'
                  : 'Use the account password for the target SMB share.',
            ),
            const SizedBox(height: 10),
          ],

          if (_repoType == 'webdav') ...[
            _field(
              ctrl: _urlCtrl,
              label: 'WebDAV URL',
              hint: 'https://example.com/remote.php/webdav/',
              icon: Icons.link_rounded,
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _webdavVendor,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'WebDAV vendor',
                prefixIcon: const Icon(Icons.public_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                filled: true,
                fillColor: cs.surface,
              ),
              items: const [
                DropdownMenuItem(
                  value: 'other',
                  child: Text('Other / generic'),
                ),
                DropdownMenuItem(value: 'nextcloud', child: Text('Nextcloud')),
                DropdownMenuItem(value: 'owncloud', child: Text('ownCloud')),
                DropdownMenuItem(
                  value: 'fastmail',
                  child: Text('Fastmail Files'),
                ),
                DropdownMenuItem(
                  value: 'sharepoint',
                  child: Text('SharePoint Online'),
                ),
                DropdownMenuItem(
                  value: 'sharepoint-ntlm',
                  child: Text('SharePoint NTLM'),
                ),
                DropdownMenuItem(
                  value: 'rclone',
                  child: Text('rclone WebDAV server'),
                ),
              ],
              onChanged: _isLoading
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() => _webdavVendor = value);
                      }
                    },
            ),
            const SizedBox(height: 10),
            _field(
              ctrl: _userCtrl,
              label: 'WebDAV Username',
              hint: _webdavVendor == 'sharepoint-ntlm'
                  ? 'DOMAIN\\username'
                  : 'username',
              icon: Icons.person_outline_rounded,
            ),
            const SizedBox(height: 10),
            _field(
              ctrl: _backendPasswordCtrl,
              label: 'WebDAV Password',
              hint: 'Password for the WebDAV account',
              icon: Icons.key_rounded,
              obscure: _obscureBackendPwd,
              suffixIcon: IconButton(
                tooltip: _obscureBackendPwd
                    ? 'Show backend password'
                    : 'Hide backend password',
                icon: Icon(
                  _obscureBackendPwd
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () =>
                    setState(() => _obscureBackendPwd = !_obscureBackendPwd),
              ),
            ),
            const SizedBox(height: 10),
          ],

          _field(
            ctrl: _pathCtrl,
            label: _pathLabel,
            hint: _pathHint,
            icon: _repoType == 'local'
                ? Icons.folder_open_rounded
                : Icons.dns_rounded,
            onPickFolder:
                _repoType == 'local' &&
                    canCreateLocalRepository &&
                    localRepositoryCreationSupport.supportsFolderPicker
                ? _pickRepoFolder
                : null,
            helper: _pathHelper,
          ),

          // Creation note for local path (create mode)
          if (widget.isCreate &&
              _repoType == 'local' &&
              canCreateLocalRepository) ...[
            const SizedBox(height: 6),
            _buildCreationNote(context),
          ],
          const SizedBox(height: 10),

          // Password
          TextField(
            controller: _passwordCtrl,
            obscureText: _obscurePwd,
            decoration: InputDecoration(
              labelText: 'Repository Password',
              hintText: widget.isCreate
                  ? 'Choose a strong password'
                  : 'Enter password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                tooltip: _obscurePwd ? 'Show password' : 'Hide password',
                icon: Icon(
                  _obscurePwd
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () => setState(() => _obscurePwd = !_obscurePwd),
              ),
              helperText: widget.isCreate
                  ? 'Store this safely — data is unrecoverable without it'
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              filled: true,
              fillColor: cs.surface,
            ),
          ),
          if (widget.isCreate) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _confirmPasswordCtrl,
              obscureText: _obscureConfirmPwd,
              decoration: InputDecoration(
                labelText: 'Confirm Password',
                hintText: 'Re-enter password',
                prefixIcon: const Icon(Icons.lock_reset_rounded),
                suffixIcon: IconButton(
                  tooltip: _obscureConfirmPwd
                      ? 'Show password confirmation'
                      : 'Hide password confirmation',
                  icon: Icon(
                    _obscureConfirmPwd
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _obscureConfirmPwd = !_obscureConfirmPwd),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                filled: true,
                fillColor: cs.surface,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: appTheme.successSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: appTheme.success.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.save_rounded, size: 16, color: appTheme.success),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Password will be saved securely on this device',
                      style: TextStyle(
                        fontSize: 12,
                        color: appTheme.success.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 6),
            InkWell(
              onTap: () =>
                  setState(() => _rememberPassword = !_rememberPassword),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  children: [
                    Checkbox(
                      value: _rememberPassword,
                      activeColor: cs.primary,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (v) =>
                          setState(() => _rememberPassword = v ?? true),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Remember password',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            _rememberPassword
                                ? 'Saved securely — no need to re-enter'
                                : 'You will be asked each time you back up',
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurface.withValues(alpha: 0.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),

          // Submit
          FilledButton.icon(
            onPressed: _isLoading ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: accentColor,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: _isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    widget.isCreate
                        ? Icons.rocket_launch_rounded
                        : Icons.link_rounded,
                  ),
            label: Text(
              widget.isCreate ? 'Initialize Repository' : 'Connect Repository',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCreationNote(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: appTheme.infoSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 15, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'A new folder with the repository name will be created at this location.',
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController ctrl,
    required String label,
    required String hint,
    required IconData icon,
    VoidCallback? onPickFolder,
    String? helper,
    bool obscure = false,
    TextInputType? keyboardType,
    Widget? suffixIcon,
  }) {
    final cs = Theme.of(context).colorScheme;
    if (onPickFolder != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onPickFolder,
            borderRadius: BorderRadius.circular(12),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: label,
                hintText: hint,
                prefixIcon: Icon(icon),
                suffixIcon: const Icon(Icons.drive_folder_upload_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                filled: true,
                fillColor: cs.surface,
              ),
              child: Text(
                ctrl.text.trim().isEmpty ? hint : ctrl.text.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ctrl.text.trim().isEmpty
                      ? cs.onSurface.withValues(alpha: 0.55)
                      : cs.onSurface,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: ctrl,
            decoration: InputDecoration(
              labelText: '$label (manual path)',
              hintText: hint,
              helperText:
                  helper ??
                  'Tap the picker above to choose a folder, or type a path here.',
              prefixIcon: const Icon(Icons.edit_location_alt_rounded),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              filled: true,
              fillColor: cs.surface,
            ),
          ),
        ],
      );
    }

    return TextField(
      controller: ctrl,
      obscureText: obscure,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        prefixIcon: Icon(icon),
        suffixIcon: suffixIcon,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        filled: true,
        fillColor: cs.surface,
      ),
    );
  }

  Future<void> _pickRepoFolder() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select repository folder',
    );
    if (dir != null) {
      setState(() => _pathCtrl.text = dir);
    }
  }

  Future<void> _submit() async {
    final path = _pathCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    final remoteName = _remoteCtrl.text.trim();

    if (_repoType == 'local' &&
        !RepositoryCapabilities.canCreateLocalRepository) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            RepositoryCapabilities.localRepositoryCreationUnavailableReason,
          ),
        ),
      );
      return;
    }

    if (path.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Path and password are required')),
      );
      return;
    }
    if (widget.isCreate) {
      final confirm = _confirmPasswordCtrl.text.trim();
      if (confirm.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please confirm your password')),
        );
        return;
      }
      if (password != confirm) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Passwords do not match')));
        return;
      }
    }
    if (_repoType != 'local' && remoteName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Remote name is required for cloud repos'),
        ),
      );
      return;
    }

    final backendValidationError = _validateBackendFields();
    if (backendValidationError != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(backendValidationError)));
      return;
    }

    setState(() => _isLoading = true);

    try {
      final repository = widget.ref.read(ffiRepositoryProvider);
      final repositorySessionFacade = widget.ref.read(
        selectedRepositorySessionFacadeProvider,
      );
      final effectiveRemote = _repoType == 'local' ? 'local' : remoteName;
      final inlineConfig = _buildInlineRcloneConfig();

      if (inlineConfig != null) {
        await repository.registerRemote(effectiveRemote, inlineConfig);
      }

      if (widget.isCreate) {
        await repository.initRepository(effectiveRemote, path, password);
      } else {
        final temporaryRepository = RepositoryConfig(
          id: 'setup-preview',
          name: _repositoryName(effectiveRemote, path),
          path: path,
          password: password,
          rcloneConfig: inlineConfig == null ? null : jsonEncode(inlineConfig),
          type: _repoType,
          remoteName: effectiveRemote,
        );
        final session = await repositorySessionFacade.connectRepository(
          temporaryRepository,
          serializedRemoteConfig: inlineConfig == null
              ? null
              : jsonEncode(inlineConfig),
        );
        await session.ffiRepository.check(password);
      }

      final repo = RepositoryConfig(
        id: const Uuid().v4(),
        name: _repositoryName(effectiveRemote, path),
        path: path,
        password: (widget.isCreate || _rememberPassword) ? password : '',
        rcloneConfig: inlineConfig == null ? null : jsonEncode(inlineConfig),
        type: _repoType,
        remoteName: effectiveRemote,
      );

      await widget.ref
          .read(repositoryConfigServiceProvider)
          .addRepository(repo);

      final syncPreferences = await widget.ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      if (syncPreferences.syncOnConfigurationChange) {
        try {
          await widget.ref
              .read(mirroredRepositorySyncServiceProvider)
              .pushLocalRepositories(onlyRepository: repo);
        } catch (_) {
          // Ignore backend sync failures during local setup.
        }
      }

      final onCompleted = widget.onCompleted;
      if (onCompleted != null) {
        await onCompleted();
      } else if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const DashboardScreen()),
        );
      }
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        final isPasswordError = e is FfiException && e.isWrongPassword;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isPasswordError
                  ? 'Wrong password — please check and try again'
                  : '${widget.isCreate ? "Creation" : "Connection"} failed: $e',
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }
}

class _InlineSetupNotice extends StatelessWidget {
  final String message;

  const _InlineSetupNotice({required this.message});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: cs.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Provider bottom sheet ─────────────────────────────────────────────────────

void _showProviderSheet(BuildContext context, WidgetRef ref, String provider) {
  final isCloudflareGuided = provider == 'cloudflare';

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _ProviderSheet(
      provider: provider,
      isCloudflareGuided: isCloudflareGuided,
      ref: ref,
    ),
  );
}

class _ProviderSheet extends StatefulWidget {
  final String provider;
  final bool isCloudflareGuided;
  final WidgetRef ref;

  const _ProviderSheet({
    required this.provider,
    required this.isCloudflareGuided,
    required this.ref,
  });

  @override
  State<_ProviderSheet> createState() => _ProviderSheetState();
}

class _ProviderSheetState extends State<_ProviderSheet> {
  final _passwordCtrl = TextEditingController();
  // OAuth providers: this becomes the repo/folder name chosen after sign-in
  // Cloudflare: bucket path
  final _pathCtrl = TextEditingController(text: 'restic-backups');
  final _cfApiTokenCtrl = TextEditingController();
  final _customClientIdCtrl = TextEditingController();
  final _customClientSecretCtrl = TextEditingController();

  bool _isLoading = false;
  bool _useCustomProviderCredentials = false;

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _pathCtrl.dispose();
    _cfApiTokenCtrl.dispose();
    _customClientIdCtrl.dispose();
    _customClientSecretCtrl.dispose();
    super.dispose();
  }

  bool get _isOAuthProvider =>
      widget.provider == 'google' ||
      widget.provider == 'onedrive' ||
      widget.provider == 'dropbox';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 24,
        right: 24,
        top: 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              _sheetTitle(),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),

            // Info banner for OAuth providers explaining the folder-picker step
            if (_isOAuthProvider) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 15,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'After signing in, you\'ll pick a folder in your '
                        '${widget.provider == 'google'
                            ? 'Google Drive'
                            : widget.provider == 'onedrive'
                            ? 'OneDrive'
                            : 'Dropbox'}. '
                        'A new sub-folder named after your repository will be '
                        'created there automatically.',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'OAuth app',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ChoiceChip(
                    label: const Text('Server-managed'),
                    selected: !_useCustomProviderCredentials,
                    onSelected: _isLoading
                        ? null
                        : (_) => setState(() {
                            _useCustomProviderCredentials = false;
                          }),
                  ),
                  ChoiceChip(
                    label: const Text('Custom app'),
                    selected: _useCustomProviderCredentials,
                    onSelected: _isLoading
                        ? null
                        : (_) => setState(() {
                            _useCustomProviderCredentials = true;
                          }),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Text(
                  _useCustomProviderCredentials
                      ? 'Use your own OAuth app registration. If you already saved one on another device, leave the fields below blank and continue.'
                      : 'Use the sync backend to start and exchange OAuth with the server-managed app. Client secrets stay off the frontend.',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.75),
                  ),
                ),
              ),
              if (_useCustomProviderCredentials) ...[
                const SizedBox(height: 12),
                _field(
                  _customClientIdCtrl,
                  'Custom OAuth Client ID',
                  hint: 'Paste the client ID to save or replace it',
                  helper:
                      'Optional if a custom app was already saved to the sync backend for this provider.',
                ),
                const SizedBox(height: 12),
                _field(
                  _customClientSecretCtrl,
                  'Custom OAuth Client Secret',
                  hint: 'Paste the client secret if your provider requires it',
                  helper:
                      'Leave blank for providers that do not issue a secret to public clients.',
                ),
              ],
              const SizedBox(height: 16),
            ],

            if (widget.isCloudflareGuided) ...[
              _field(
                _cfApiTokenCtrl,
                'Cloudflare API Token',
                hint: 'Paste your API token',
                helper:
                    'Create at dash.cloudflare.com → My Profile → API Tokens',
              ),
              const SizedBox(height: 12),
            ],

            if (_isOAuthProvider)
              _field(
                _pathCtrl,
                'Repository folder name',
                hint: 'restic-backups',
                helper:
                    'A folder with this name will be created inside the location you choose after sign-in',
              )
            else
              _field(
                _pathCtrl,
                widget.provider == 'cloudflare' ? 'Bucket Name' : 'Folder path',
                hint: widget.provider == 'cloudflare'
                    ? 'my-r2-bucket'
                    : 'restic-backups',
              ),
            const SizedBox(height: 12),

            _field(
              _passwordCtrl,
              'Encryption password',
              obscure: true,
              helper:
                  'Choose a strong password — required to access your backup',
            ),
            const SizedBox(height: 24),

            FilledButton(
              onPressed: _isLoading ? null : _onConnect,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      widget.isCloudflareGuided
                          ? 'Fetch Buckets'
                          : 'Sign in & choose folder',
                    ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    String? hint,
    bool obscure = false,
    String? helper,
  }) {
    return TextField(
      controller: ctrl,
      obscureText: obscure,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 2,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  String _sheetTitle() {
    switch (widget.provider) {
      case 'google':
        return 'Connect Google Drive';
      case 'onedrive':
        return 'Connect Microsoft OneDrive';
      case 'dropbox':
        return 'Connect Dropbox';
      case 'cloudflare':
        return 'Connect Cloudflare R2';
      default:
        return 'Connect Cloud Storage';
    }
  }

  Future<void> _onConnect() async {
    final path = _pathCtrl.text.trim();
    final encryptionPassword = _passwordCtrl.text.trim();
    final apiToken = _cfApiTokenCtrl.text.trim();
    final customClientId = _customClientIdCtrl.text.trim();
    final customClientSecret = _customClientSecretCtrl.text.trim();

    if (path.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Path / name is required')));
      return;
    }

    if (encryptionPassword.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password and path / name are required')),
      );
      return;
    }

    if (widget.isCloudflareGuided) {
      if (apiToken.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cloudflare API Token is required')),
        );
        return;
      }
    }

    if (_useCustomProviderCredentials &&
        customClientSecret.isNotEmpty &&
        customClientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Client ID is required when saving a custom OAuth app'),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      if (_isOAuthProvider &&
          _useCustomProviderCredentials &&
          customClientId.isNotEmpty) {
        await widget.ref
            .read(syncClientServiceProvider)
            .saveCustomOAuthApp(
              provider: widget.provider,
              clientId: customClientId,
              clientSecret: customClientSecret,
            );
      }

      final notifier = widget.ref.read(oAuthControllerProvider.notifier);
      if (!mounted) {
        return;
      }

      Navigator.pop(context);

      if (widget.isCloudflareGuided) {
        await notifier.startCloudflareGuided(
          apiToken: apiToken,
          password: encryptionPassword,
          path: path,
        );
      } else {
        await notifier.startOAuth(
          provider: widget.provider,
          password: encryptionPassword,
          path: path,
          useCustomProviderCredentials: _useCustomProviderCredentials,
          clientIdHint: customClientId.isNotEmpty ? customClientId : null,
        );
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
      setState(() => _isLoading = false);
    }
  }
}

// ── OAuth progress overlay ────────────────────────────────────────────────────

class _OAuthOverlay extends ConsumerWidget {
  final OAuthProgressState status;
  final Object? error;

  const _OAuthOverlay({required this.status, this.error});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Container(
      color: cs.surface.withValues(alpha: 0.95),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 64).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: AccessibleStatus(
                    message: '${status.title}. ${status.detail}',
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (status.step == OAuthStep.selectBucket)
                          const _BucketPicker()
                        else if (status.step == OAuthStep.selectFolder)
                          const _FolderPicker()
                        else if (status.step == OAuthStep.done)
                          _doneContent(context, cs, appTheme)
                        else if (status.step == OAuthStep.error ||
                            error != null)
                          _errorContent(context, ref, cs, appTheme)
                        else
                          _progressContent(ref, cs),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _progressContent(WidgetRef ref, ColorScheme cs) {
    final progress = status.totalStages == 0
        ? null
        : status.currentStage / status.totalStages;
    return Column(
      children: [
        CircularProgressIndicator(color: cs.primary),
        const SizedBox(height: 24),
        Text(
          status.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          status.detail,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: cs.onSurface.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            backgroundColor: cs.surfaceContainerHighest,
            color: cs.primary,
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            status.totalStages == 0
                ? 'Preparing'
                : 'Step ${status.currentStage} of ${status.totalStages}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _StageTimeline(status: status),
        const SizedBox(height: 20),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _doneContent(
    BuildContext context,
    ColorScheme cs,
    AppThemeTokens appTheme,
  ) {
    return Column(
      children: [
        Icon(Icons.check_circle_rounded, color: appTheme.success, size: 64),
        const SizedBox(height: 16),
        Text(
          'Connected!',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          status.detail,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: cs.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Widget _errorContent(
    BuildContext context,
    WidgetRef ref,
    ColorScheme cs,
    AppThemeTokens appTheme,
  ) {
    return Column(
      children: [
        Icon(Icons.error_outline_rounded, color: cs.error, size: 64),
        const SizedBox(height: 16),
        Text(
          status.title.isEmpty ? 'Something went wrong' : status.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          error?.toString() ?? 'An error occurred',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurface.withValues(alpha: 0.8)),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try Again'),
        ),
      ],
    );
  }
}

class _StageTimeline extends StatelessWidget {
  final OAuthProgressState status;

  const _StageTimeline({required this.status});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final stages = _stagesForProvider(status.provider);

    return Column(
      children: [
        for (var index = 0; index < stages.length; index++)
          Padding(
            padding: EdgeInsets.only(
              bottom: index == stages.length - 1 ? 0 : 10,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  index + 1 < status.currentStage
                      ? Icons.check_circle_rounded
                      : index + 1 == status.currentStage
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: index + 1 <= status.currentStage
                      ? cs.primary
                      : cs.onSurface.withValues(alpha: 0.25),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stages[index],
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: index + 1 == status.currentStage
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: index + 1 <= status.currentStage
                          ? cs.onSurface
                          : cs.onSurface.withValues(alpha: appTheme.mutedLow),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  List<String> _stagesForProvider(String provider) {
    if (provider == 'cloudflare') {
      return const [
        'Read cloud account',
        'Choose or confirm the destination bucket',
        'Create cloud credentials',
        'Build the remote configuration',
        'Connect the cloud backend',
        'Initialize the encrypted repository',
        'Save the repository locally',
      ];
    }

    return const [
      'Open the provider authorization page',
      'Wait for browser sign-in to finish',
      'Exchange the authorization for credentials',
      'Load provider-specific cloud details',
      'Build the remote configuration',
      'Connect to cloud & verify access',
      'Choose a folder on the cloud storage',
      'Initialize the encrypted repository',
      'Save the repository locally',
    ];
  }
}

// ── Cloudflare bucket picker ──────────────────────────────────────────────────

class _BucketPicker extends ConsumerWidget {
  const _BucketPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final buckets = controller.pendingBuckets;
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Column(
      children: [
        const Icon(Icons.storage_rounded, size: 48),
        const SizedBox(height: 16),
        Text(
          'Select R2 Bucket',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Choose the bucket to use as the backup destination.',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurface.withValues(alpha: 0.6)),
        ),
        const SizedBox(height: 20),
        ...buckets.map(
          (b) => Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: const Icon(Icons.folder_rounded),
              title: Text(b.bucketName),
              subtitle: Text(b.accountId, style: const TextStyle(fontSize: 11)),
              onTap: () => controller.selectBucket(b.bucketName),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

// ── Cloud folder picker (Google Drive / OneDrive) ─────────────────────────────

class _FolderPicker extends ConsumerStatefulWidget {
  const _FolderPicker();

  @override
  ConsumerState<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends ConsumerState<_FolderPicker> {
  final _newFolderCtrl = TextEditingController();

  @override
  void dispose() {
    _newFolderCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final status =
        ref.watch(oAuthControllerProvider).value ??
        const OAuthProgressState.idle();
    final folders = controller.pendingFolders;
    final repoName = controller.pendingRepoName;
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final isBusy = status.isBusy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.folder_open_rounded, size: 48),
        const SizedBox(height: 16),
        const Text(
          'Choose a folder',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          'Select where to store the repository. A new restic folder named '
          '"$repoName" will be created inside the chosen location.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: cs.onSurface.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 8),
        // Hint banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.create_new_folder_outlined,
                size: 15,
                color: cs.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'The repository folder "$repoName" will be created inside the location you select.',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (status.actionError != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: appTheme.dangerSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: appTheme.danger.withValues(alpha: 0.3)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline_rounded, size: 16, color: cs.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    status.actionError!,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: appTheme.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _newFolderCtrl,
          enabled: !isBusy,
          decoration: InputDecoration(
            labelText: 'Create a new parent folder',
            hintText: 'e.g. Backups',
            helperText:
                'A new folder will be created on the cloud, then the repository will be placed inside it.',
            prefixIcon: const Icon(Icons.create_new_folder_outlined),
            suffixIcon: TextButton(
              onPressed: isBusy
                  ? null
                  : () => controller.createFolder(_newFolderCtrl.text),
              child: const Text('Create & use'),
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onSubmitted: isBusy
              ? null
              : (_) => controller.createFolder(_newFolderCtrl.text),
        ),
        const SizedBox(height: 16),
        if (isBusy) ...[
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status.detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        AbsorbPointer(
          absorbing: isBusy,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.cloud_rounded),
                  title: const Text('Root (top level)'),
                  subtitle: const Text(
                    'Create the repository folder at the top level of your storage',
                  ),
                  onTap: () => controller.selectFolder(null),
                ),
              ),
              if (folders.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No top-level folders found. You can use the root location or create a new folder above.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    'Or choose an existing folder:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: SingleChildScrollView(
                    child: Column(
                      children: folders
                          .map(
                            (f) => Card(
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              child: ListTile(
                                leading: const Icon(Icons.folder_rounded),
                                title: Text(f.name),
                                onTap: () => controller.selectFolder(f.path),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
