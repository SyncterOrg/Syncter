import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/notifications/local_notification_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/appearance_settings.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/presentation/vault_security_screen.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/sync_client_service.dart';
import '../../auth/presentation/login_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../recovery/presentation/cloud_recovery_screen.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../../sync/data/synced_settings_sync_service.dart';
import '../../sync/presentation/sync_conflicts_screen.dart';
import '../application/pending_sign_out_provider.dart';
import '../data/backup_defaults_service.dart';
import '../data/sync_preferences_service.dart';
import 'security_screen.dart';
import 'tone_form_widgets.dart';

/// Shown in About. Keep in sync with the `version` in `pubspec.yaml`.
const _appVersion = '1.0.0';

enum _SettingsSection {
  passwordRecovery,
  syncDevices,
  syncTiming,
  appearance,
  notifications,
  advanced,
  about,
  session,
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.rootTab = false});

  final bool rootTab;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _showHowItWorks = false;
  bool _showPrivacy = false;
  bool _syncing = false;
  final Map<_SettingsSection, GlobalKey> _sectionKeys = {};
  _SettingsSection _section = _SettingsSection.passwordRecovery;

  GlobalKey _sectionKey(_SettingsSection section) =>
      _sectionKeys.putIfAbsent(section, () => GlobalKey());

  void _selectSection(_SettingsSection section) {
    setState(() => _section = section);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final sectionContext = _sectionKeys[section]?.currentContext;
      if (sectionContext == null) return;
      Scrollable.ensureVisible(
        sectionContext,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _runMirroredSync(BuildContext context) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final settingsResult = await ref
          .read(syncedSettingsSyncServiceProvider)
          .syncDocuments(requireConflictReview: true);
      final service = ref.read(mirroredRepositorySyncServiceProvider);
      await service.pushLocalRepositories();
      final result = await service.syncFromServer(requireConflictReview: true);
      ref.invalidate(mirroredRepositoryConflictsProvider);
      ref.invalidate(mirroredRepositoryConflictCountProvider);
      ref.invalidate(syncedSettingsConflictsProvider);
      ref.invalidate(syncedSettingsConflictCountProvider);
      ref.invalidate(totalSyncConflictCountProvider);
      ref.invalidate(syncPreferencesControllerProvider);
      ref.invalidate(appearanceSettingsControllerProvider);
      ref.invalidate(globalBackupDefaultsProvider);
      ref.invalidate(repositoriesProvider);

      if (!context.mounted) {
        return;
      }

      final skipped = result.skipped && settingsResult.skipped;
      final totalConflicts =
          result.conflictCount + settingsResult.conflictCount;
      final changeCount =
          settingsResult.pushedCount +
          settingsResult.pulledCount +
          result.importedCount +
          result.updatedCount;
      if (skipped) {
        showToneToast(
          context,
          message: 'Sign in to the sync service before running sync.',
          type: ToneToastType.warning,
        );
      } else {
        final String message;
        if (totalConflicts > 0) {
          message =
              'Sync complete. $changeCount ${_plural(changeCount, 'change')} '
              'applied; $totalConflicts ${_plural(totalConflicts, 'conflict')} '
              'to review.';
        } else if (changeCount == 0) {
          message = 'Sync complete. Everything is up to date.';
        } else {
          message =
              'Sync complete. $changeCount '
              '${_plural(changeCount, 'change')} applied.';
        }
        showToneToast(context, message: message, type: ToneToastType.success);
      }
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: 'Sync could not finish. Please try again.',
        ),
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// Asks once (the OS only prompts the first time); on iOS also opens the
  /// app's page in Settings, where a past "Don't Allow" can be changed.
  Future<void> _openNotificationSettings(
    LocalNotificationService notifications,
  ) async {
    await notifications.requestPermission();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await launchUrl(Uri.parse('app-settings:'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final userAsync = ref.watch(authControllerProvider);
    final user = userAsync.value;
    final appearanceAsync = ref.watch(appearanceSettingsControllerProvider);
    final appearance =
        appearanceAsync.asData?.value ?? AppearanceSettings.defaults;
    final serverUrlAsync = ref.watch(syncServerUrlProvider);
    final defaultsAsync = ref.watch(globalBackupDefaultsProvider);
    final signingOut = ref.watch(pendingSignOutProvider);
    final hasAccount = user != null && !signingOut;
    final email = hasAccount ? user.email : null;
    final notifications = ref.read(localNotificationServiceProvider);
    final wide = MediaQuery.sizeOf(context).width >= 1000;

    final navItems = <(_SettingsSection, String, String)>[
      (
        _SettingsSection.passwordRecovery,
        'Password & recovery',
        'Syncter password · Cloud Recovery',
      ),
      if (hasAccount)
        (
          _SettingsSection.syncDevices,
          'Sync across devices',
          '${email ?? ''} · Account security',
        )
      else
        (
          _SettingsSection.syncDevices,
          'Sync across devices',
          'Sign in to sync',
        ),
      if (hasAccount)
        (
          _SettingsSection.syncTiming,
          'When Syncter syncs',
          'Sync on app launch · Sync interval',
        ),
      (_SettingsSection.appearance, 'Appearance', 'System · Light · Dark'),
      if (notifications.isSupported)
        (
          _SettingsSection.notifications,
          'Notifications',
          'Backup notifications',
        ),
      (
        _SettingsSection.advanced,
        'Advanced',
        'Default backup compression · Browse cache',
      ),
      (
        _SettingsSection.about,
        'About & help',
        'Syncter · How Syncter works · Privacy',
      ),
      if (hasAccount) (_SettingsSection.session, 'Session', 'Sign out'),
    ];
    var activeSection = _section;
    if (!navItems.any((item) => item.$1 == activeSection)) {
      activeSection = _SettingsSection.passwordRecovery;
    }

    final sections = <(_SettingsSection, Widget)>[
      (_SettingsSection.passwordRecovery, _passwordRecoveryGroup(context)),
      (
        _SettingsSection.syncDevices,
        _syncDevicesGroup(context, email, serverUrlAsync),
      ),
      if (hasAccount)
        (
          _SettingsSection.syncTiming,
          _syncTimingSection(context, hasAccount: hasAccount),
        ),
      (_SettingsSection.appearance, _appearanceGroup(context, appearance)),
      if (notifications.isSupported)
        (
          _SettingsSection.notifications,
          _notificationsGroup(context, notifications),
        ),
      (_SettingsSection.advanced, _advancedSection(context, defaultsAsync)),
      (_SettingsSection.about, _aboutSection(context)),
      if (hasAccount) (_SettingsSection.session, _sessionGroup(context)),
    ];

    final Widget body;
    if (wide) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: _buildNav(
                context,
                navItems,
                active: activeSection,
                onSelect: _selectSection,
              ),
            ),
          ),
          const SizedBox(width: 32),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < sections.length; i++) ...[
                    if (i > 0) const SizedBox(height: 24),
                    KeyedSubtree(
                      key: _sectionKey(sections[i].$1),
                      child: sections[i].$2,
                    ),
                  ],
                  const SizedBox(height: 48),
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) const SizedBox(height: 32),
            sections[i].$2,
          ],
        ],
      );
    }

    final header = widget.rootTab
        ? Semantics(
            header: true,
            child: Text(
              'Settings',
              style: wide
                  ? context.tonePushedTitle.copyWith(
                      fontSize: 30,
                      letterSpacing: -1.0,
                    )
                  : context.toneTabTitle,
            ),
          )
        : QuietHeader(
            title: 'Settings',
            onBack: () => Navigator.of(context).maybePop(),
          );

    if (wide) {
      return QuietPage(
        maxWidth: 1160,
        vertical: 40,
        scrollable: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            const SizedBox(height: 32),
            Expanded(child: body),
          ],
        ),
      );
    }

    return QuietPage(
      maxWidth: 720,
      vertical: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 32),
          body,
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _buildNav(
    BuildContext context,
    List<(_SettingsSection, String, String)> items, {
    required _SettingsSection active,
    required ValueChanged<_SettingsSection> onSelect,
  }) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Sections'),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: mono.surface,
            border: Border.all(color: mono.line),
            borderRadius: BorderRadius.circular(ToneRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 16,
                    color: mono.line,
                  ),
                _NavRow(
                  title: items[i].$2,
                  subtitle: items[i].$3,
                  selected: items[i].$1 == active,
                  onTap: () => onSelect(items[i].$1),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _passwordRecoveryGroup(BuildContext context) {
    return ToneGroup(
      label: 'Password & recovery',
      children: [
        ToneListRow(
          title: 'Syncter password',
          subtitle: 'Change it, get a recovery code, or lock now',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const VaultSecurityScreen(),
            ),
          ),
        ),
        ToneListRow(
          title: 'Cloud Recovery',
          subtitle: 'Optional provider-assisted recovery',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const CloudRecoveryScreen(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _syncDevicesGroup(
    BuildContext context,
    String? email,
    AsyncValue<String> serverUrlAsync,
  ) {
    if (email == null) {
      return ToneGroup(
        label: 'Sync across devices',
        children: [
          ToneListRow(
            key: AppTestKeys.account,
            title: 'Sign in to sync',
            subtitle:
                'Optional. Keeps settings and backup locations the same on '
                'all your devices. Separate from your Syncter password.',
            onTap: () {
              // Signing in is a full-screen flow; keep it above the tab bar.
              Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute(builder: (context) => const LoginScreen()),
              );
            },
          ),
        ],
      );
    }

    void editServer() {
      setState(() => _section = _SettingsSection.syncDevices);
      _showSyncServerSheet(context, ref);
    }

    return ToneGroup(
      label: 'Sync across devices',
      children: [
        ToneListRow(title: email, trailingChevron: false),
        ToneListRow(
          title: 'Sync server',
          subtitle: switch (serverUrlAsync) {
            AsyncData(:final value) => value,
            AsyncError() => 'Sync server is unavailable.',
            _ => 'Loading sync server…',
          },
          trailingChevron: false,
          trailing: Semantics(
            button: true,
            label: 'Edit sync server address',
            excludeSemantics: true,
            onTap: editServer,
            child: ToneRowAction(label: 'Edit', onTap: editServer),
          ),
        ),
        ToneListRow(
          title: 'Account security',
          subtitle: 'Two-factor authentication and email verification',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const SecurityScreen()),
          ),
        ),
      ],
    );
  }

  Widget _appearanceGroup(BuildContext context, AppearanceSettings appearance) {
    return ToneGroup(
      label: 'Appearance',
      children: [
        for (final mode in ThemeMode.values)
          ToneListRow(
            title: _themeModeLabel(mode),
            trailingChevron: false,
            trailing: appearance.themeMode == mode
                ? QuietGlyph('check', size: 16, color: context.mono.ink)
                : null,
            trailingGap: 16,
            onTap: () => ref
                .read(appearanceSettingsControllerProvider.notifier)
                .updateThemeMode(mode),
          ),
      ],
    );
  }

  Widget _notificationsGroup(
    BuildContext context,
    LocalNotificationService notifications,
  ) {
    return ToneGroup(
      label: 'Notifications',
      children: [
        ToneListRow(
          title: 'Backup notifications',
          subtitle: defaultTargetPlatform == TargetPlatform.iOS
              ? 'Progress and results. Turn them on or off in iOS Settings.'
              : 'Progress and results while backups run.',
          onTap: () => _openNotificationSettings(notifications),
        ),
      ],
    );
  }

  Widget _advancedSection(
    BuildContext context,
    AsyncValue<GlobalBackupDefaults> defaultsAsync,
  ) {
    final compression = normalizeBackupCompression(
      defaultsAsync.asData?.value.compression,
    );
    final children = <Widget>[
      ToneListRow(
        title: 'Default backup compression',
        subtitle: '${backupCompressionLabel(compression)} for new backups.',
        onTap: () {
          setState(() => _section = _SettingsSection.advanced);
          _showGlobalCompressionSheet(context, ref);
        },
      ),
      ...defaultsAsync.when(
        data: (defaults) => [
          ToneListRow(
            title: 'Browse cache',
            subtitle:
                'Up to ${defaults.browseCacheMemoryCapMB} MB kept in memory.',
            onTap: () {
              setState(() => _section = _SettingsSection.advanced);
              _showMemoryCapSheet(
                context,
                ref,
                defaults.browseCacheMemoryCapMB,
              );
            },
          ),
        ],
        loading: () => [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            child: Semantics(
              label: 'Loading browse cache settings',
              liveRegion: true,
              child: Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ),
            ),
          ),
        ],
        error: (error, _) => [
          _InlineError(
            message: uiErrorMessage(
              error,
              fallback:
                  'The browse cache setting could not be loaded. '
                  'Please try again.',
            ),
            onRetry: () => ref.invalidate(globalBackupDefaultsProvider),
          ),
        ],
      ),
    ];
    return ToneGroup(label: 'Advanced', children: children);
  }

  Widget _syncTimingSection(BuildContext context, {required bool hasAccount}) {
    final syncPreferencesAsync = ref.watch(syncPreferencesControllerProvider);
    final conflictCountAsync = ref.watch(totalSyncConflictCountProvider);

    return syncPreferencesAsync.when(
      data: (settings) {
        final notifier = ref.read(syncPreferencesControllerProvider.notifier);

        Future<void> update(
          SyncPreferences Function(SyncPreferences current) transform,
        ) {
          return notifier.updateWith(transform);
        }

        return ToneGroup(
          label: 'When Syncter syncs',
          children: [
            _toggleRow(
              title: 'Sync on app launch',
              value: settings.syncOnLaunch,
              onChanged: (value) =>
                  update((current) => current.copyWith(syncOnLaunch: value)),
            ),
            _toggleRow(
              title: 'Sync when you return to Syncter',
              value: settings.syncOnResume,
              onChanged: (value) =>
                  update((current) => current.copyWith(syncOnResume: value)),
            ),
            _toggleRow(
              title: 'Sync after backup completes',
              value: settings.syncAfterBackup,
              onChanged: (value) =>
                  update((current) => current.copyWith(syncAfterBackup: value)),
            ),
            _toggleRow(
              title: 'Sync after storage changes',
              value: settings.syncOnConfigurationChange,
              onChanged: (value) => update(
                (current) => current.copyWith(syncOnConfigurationChange: value),
              ),
            ),
            _toggleRow(
              title: 'Sync on a schedule',
              value: settings.periodicSyncEnabled,
              onChanged: (value) => update(
                (current) => current.copyWith(periodicSyncEnabled: value),
              ),
            ),
            if (settings.periodicSyncEnabled)
              ToneListRow(
                title: 'Sync interval',
                trailingChevron: false,
                trailing: Semantics(
                  label: 'Sync interval',
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: settings.periodicIntervalMinutes,
                      icon: const SizedBox.shrink(),
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: context.mono.muted,
                      ),
                      dropdownColor: context.mono.surface,
                      items: syncIntervalOptions
                          .map(
                            (minutes) => DropdownMenuItem<int>(
                              value: minutes,
                              child: Text(syncIntervalLabel(minutes)),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        update(
                          (current) =>
                              current.copyWith(periodicIntervalMinutes: value),
                        );
                      },
                    ),
                  ),
                ),
              ),
            _toggleRow(
              title: 'Review changes before applying',
              description: 'Ask before overwriting a newer version.',
              value: settings.requireConflictReview,
              onChanged: (value) => update(
                (current) => current.copyWith(requireConflictReview: value),
              ),
            ),
            ToneListRow(
              title: 'Sync now',
              subtitle: _syncing
                  ? 'Syncing…'
                  : hasAccount
                  ? null
                  : 'Sign in first.',
              trailingChevron: false,
              progress: _syncing ? 0.35 : null,
              progressRole: ToneRole.violet,
              onTap: hasAccount ? () => _runMirroredSync(context) : null,
            ),
            ToneListRow(
              title: 'Review sync conflicts',
              subtitle: switch (conflictCountAsync) {
                AsyncData(:final value) when value > 0 =>
                  '$value ${_plural(value, 'conflict')} to review.',
                AsyncData() => 'No conflicts to review.',
                AsyncError() => "Sync conflicts couldn't be checked.",
                _ => 'Checking for sync conflicts…',
              },
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const SyncConflictsScreen(),
                  ),
                );
              },
            ),
          ],
        );
      },
      loading: () =>
          const ToneSkeleton(rows: 3, semanticsLabel: 'Loading sync settings'),
      error: (error, _) => ToneGroup(
        label: 'When Syncter syncs',
        children: [
          _InlineError(
            message: uiErrorMessage(
              error,
              fallback:
                  'Your sync settings could not be loaded. Please try again.',
            ),
            onRetry: () => ref.invalidate(syncPreferencesControllerProvider),
          ),
        ],
      ),
    );
  }

  Widget _toggleRow({
    required String title,
    String? description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return ToneListRow(
      title: title,
      subtitle: description,
      trailingChevron: false,
      toggled: value,
      trailing: ToneToggle(value: value, onChanged: null, visualOnly: true),
      onTap: () => onChanged(!value),
    );
  }

  Widget _aboutSection(BuildContext context) {
    const entries = [
      ('Backup', 'A copy of your files saved at a specific time.'),
      (
        'Backup location',
        'Where your backups are stored. It can be a folder on this device '
            'or storage you connect, such as Google Drive.',
      ),
      (
        'Version',
        'A saved version of your files at a specific time. Choose one when '
            'you recover.',
      ),
      ('Recover', 'Copy files from a version back to this device.'),
      ('Encryption', 'Your files are encrypted before they are uploaded.'),
    ];

    final mono = context.mono;
    return ToneGroup(
      label: 'About & help',
      children: [
        const ToneListRow(
          title: 'Syncter',
          subtitle: 'Version $_appVersion',
          trailingChevron: false,
        ),
        ToneListRow(
          title: 'How Syncter works',
          trailingChevron: false,
          trailing: QuietGlyph('chevron-right', size: 16, color: mono.faint),
          onTap: () => setState(() => _showHowItWorks = !_showHowItWorks),
        ),
        if (_showHowItWorks)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in entries) ...[
                  Text(entry.$1, style: context.toneRowTitle),
                  const SizedBox(height: 3),
                  Text(entry.$2, style: context.toneBody),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ToneListRow(
          title: 'Privacy',
          trailingChevron: false,
          trailing: QuietGlyph('chevron-right', size: 16, color: mono.faint),
          onTap: () => setState(() => _showPrivacy = !_showPrivacy),
        ),
        if (_showPrivacy)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Text(
              'Your backups go only to the backup location you choose. '
              "Syncter's sync service handles sign-in and mirrors the settings "
              'and backup location details you choose to sync between your '
              'devices. It does not run backups or store your backed-up files.',
              style: context.toneBody,
            ),
          ),
      ],
    );
  }

  Widget _sessionGroup(BuildContext context) {
    return ToneGroup(
      label: 'Session',
      children: [
        ToneListRow(
          title: 'Sign out',
          leading: const ToneRowGlyph('log-out', danger: true),
          trailingChevron: false,
          titleColor: ToneRole.rose.accent(Theme.of(context).brightness),
          onTap: _startSignOut,
        ),
      ],
    );
  }

  Future<void> _showSyncServerSheet(BuildContext context, WidgetRef ref) async {
    final String currentUrl;
    try {
      currentUrl = await ref.read(syncClientServiceProvider).getServerUrl();
    } catch (error) {
      if (!context.mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: 'Could not load the sync server address. Please try again.',
        ),
        type: ToneToastType.error,
      );
      return;
    }
    if (!context.mounted) return;

    final controller = TextEditingController(text: currentUrl);
    var saving = false;
    await showToneSheet<void>(
      context,
      title: 'Sync server address',
      builder: (sheetContext) {
        return ToneSheetControllerOwner(
          controller: controller,
          child: StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              Future<void> save() async {
                if (saving) return;
                setSheetState(() => saving = true);
                try {
                  await ref
                      .read(syncClientServiceProvider)
                      .setServerUrl(controller.text);
                } catch (error) {
                  if (!sheetContext.mounted) return;
                  setSheetState(() => saving = false);
                  showToneToast(
                    sheetContext,
                    message: uiErrorMessage(
                      error,
                      fallback:
                          'Could not save the sync server address. '
                          'Please try again.',
                    ),
                    type: ToneToastType.error,
                  );
                  return;
                }
                if (!sheetContext.mounted) return;
                ref.invalidate(syncServerUrlProvider);
                Navigator.of(sheetContext).pop();
                if (mounted) {
                  showToneToast(
                    context,
                    message: 'Sync server address updated',
                    type: ToneToastType.success,
                  );
                }
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ToneField(
                    controller: controller,
                    label: 'Sync server address',
                    hint: 'https://example.com',
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    autofocus: true,
                    onFieldSubmitted: (_) => save(),
                  ),
                  const SizedBox(height: 16),
                  ToneButton(
                    label: 'Save',
                    onPressed: saving ? null : save,
                    loading: saving,
                    expand: true,
                  ),
                  const SizedBox(height: 8),
                  ToneButton(
                    label: 'Cancel',
                    onPressed: saving
                        ? null
                        : () => Navigator.of(sheetContext).pop(),
                    kind: ToneButtonKind.quiet,
                    expand: true,
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _showGlobalCompressionSheet(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final current = await ref
        .read(backupDefaultsServiceProvider)
        .getGlobalCompression();
    if (!context.mounted) return;

    var selected = normalizeBackupCompression(current);
    await showToneSheet<void>(
      context,
      title: 'Default backup compression',
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: context.mono.surface,
                border: Border.all(color: context.mono.line),
                borderRadius: BorderRadius.circular(ToneRadius.card),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < backupCompressionModes.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 16,
                        color: context.mono.line,
                      ),
                    ToneListRow(
                      title: backupCompressionLabel(backupCompressionModes[i]),
                      minHeight: 52,
                      trailingChevron: false,
                      titleWeight: FontWeight.w500,
                      trailing: selected == backupCompressionModes[i]
                          ? Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: QuietGlyph(
                                'check',
                                size: 16,
                                color: context.mono.ink,
                              ),
                            )
                          : null,
                      onTap: () => setSheetState(
                        () => selected = backupCompressionModes[i],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(_compressionDescription(selected), style: context.toneBody),
            const SizedBox(height: 20),
            ToneButton(
              label: 'Save',
              expand: true,
              onPressed: () async {
                await ref
                    .read(backupDefaultsServiceProvider)
                    .setGlobalCompression(selected);
                if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                if (mounted) ref.invalidate(globalBackupDefaultsProvider);
              },
            ),
            const SizedBox(height: 8),
            ToneButton(
              label: 'Cancel',
              kind: ToneButtonKind.quiet,
              expand: true,
              onPressed: () => Navigator.of(sheetContext).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMemoryCapSheet(
    BuildContext context,
    WidgetRef ref,
    int currentCap,
  ) async {
    final controller = TextEditingController(text: currentCap.toString());
    await showToneSheet<void>(
      context,
      title: 'Browse cache',
      subtitle:
          'Syncter can keep recently viewed folders in memory so repeat '
          'browsing is faster. Higher limits use more memory but reduce '
          'loading.',
      builder: (sheetContext) => ToneSheetControllerOwner(
        controller: controller,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ToneField(
              controller: controller,
              label: 'Memory limit',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textInputAction: TextInputAction.done,
              trailing: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(
                  'MB',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    color: context.mono.muted,
                  ),
                ),
              ),
              onFieldSubmitted: (_) async {
                final val = int.tryParse(controller.text);
                if (val != null && val > 0) {
                  await ref
                      .read(backupDefaultsServiceProvider)
                      .setBrowseCacheMemoryCap(val);
                  if (sheetContext.mounted) {
                    ref.invalidate(globalBackupDefaultsProvider);
                    Navigator.of(sheetContext).pop();
                  }
                }
              },
            ),
            const SizedBox(height: 16),
            ToneButton(
              label: 'Save',
              expand: true,
              onPressed: () async {
                final val = int.tryParse(controller.text);
                if (val != null && val > 0) {
                  await ref
                      .read(backupDefaultsServiceProvider)
                      .setBrowseCacheMemoryCap(val);
                  if (sheetContext.mounted) {
                    ref.invalidate(globalBackupDefaultsProvider);
                    Navigator.of(sheetContext).pop();
                  }
                }
              },
            ),
            const SizedBox(height: 8),
            ToneButton(
              label: 'Cancel',
              kind: ToneButtonKind.quiet,
              expand: true,
              onPressed: () => Navigator.of(sheetContext).pop(),
            ),
          ],
        ),
      ),
    );
  }

  void _startSignOut() {
    startPendingSignOut(
      context,
      logPrefix: 'SettingsScreen',
      onError: (_) {
        if (!mounted) return;
        showToneToast(
          context,
          message: 'Could not sign out. Try again.',
          type: ToneToastType.error,
        );
      },
    );
  }

  String _themeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'System';
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
    }
  }

  String _compressionDescription(String compression) {
    switch (normalizeBackupCompression(compression)) {
      case kBackupCompressionOff:
        return 'No compression. Backups may be larger but faster to create.';
      case kBackupCompressionFastest:
        return 'Fastest backups with larger files.';
      case kBackupCompressionBetter:
        return 'A balance between backup size and speed.';
      case kBackupCompressionMax:
        return 'Smallest backups, but slower to create.';
      case kBackupCompressionAuto:
        return 'Chooses a level automatically.';
    }

    return 'Chooses a level automatically.';
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final content = Container(
      constraints: const BoxConstraints(minHeight: 64),
      margin: const EdgeInsets.all(4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: selected ? mono.tabActive : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            title,
            style: context.toneRowTitle.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.toneCaption.copyWith(fontSize: 12),
          ),
        ],
      ),
    );
    return quietTappable(
      onTap: onTap,
      selected: selected,
      borderRadius: BorderRadius.circular(10),
      child: content,
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: context.toneBody.copyWith(
                fontSize: 13,
                color: ToneRole.rose.accent(brightness),
              ),
            ),
          ),
          if (onRetry != null)
            ToneLink(
              color: ToneRole.device.accent(Theme.of(context).brightness),
              label: 'Try again',
              onTap: onRetry,
            ),
        ],
      ),
    );
  }
}

String _plural(int count, String singular) {
  return count == 1 ? singular : '${singular}s';
}
