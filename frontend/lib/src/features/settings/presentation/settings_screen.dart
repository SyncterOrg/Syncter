import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/notifications/local_notification_service.dart';
import '../../../core/platform_detection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/appearance_settings.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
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
import '../../account/application/account_status_provider.dart';
import '../../account/application/workspace_providers.dart';
import '../../account/data/engine_account.dart';
import '../../account/presentation/members_screens.dart';
import '../../account/presentation/space_sheets.dart';
import '../../account/presentation/workspace_page.dart';
import '../../account/application/two_step_status_provider.dart';
import '../../account/presentation/alerts_screen.dart';
import '../../account/presentation/devices_screen.dart';
import '../../account/presentation/recovery_key_settings_screen.dart';
import '../../account/presentation/sign_in_screen.dart';
import 'two_step_screen.dart';
import '../../app_lock/application/app_lock_controller.dart';
import '../../app_lock/data/app_lock_store.dart';
import '../../app_lock/presentation/app_lock_screens.dart';
import '../../activity/application/activity_jobs.dart';
import '../../activity/application/inline_jobs.dart';
import '../../activity/application/settings_sync_job.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../drive/presentation/drive_settings_section.dart';
import '../../permissions/application/notification_permission_controller.dart';
import '../../permissions/domain/notification_permission.dart';
import '../../files/presentation/name_search_screens.dart';
import '../../files/presentation/offline_space_screen.dart';
import '../../folder_sync/application/folder_sync_conflicts.dart';
import '../../sync/presentation/sync_conflicts_screen.dart';
import '../application/pending_sign_out_provider.dart';
import '../data/backup_defaults_service.dart';
import '../data/sync_preferences_service.dart';
import 'command_line_row.dart';
import 'desktop_background_section.dart';
import 'security_screen.dart';
import 'tone_form_widgets.dart';
import '../../../core/widgets/tone/tone_progress.dart';

/// Shown in About. Keep in sync with the `version` in `pubspec.yaml`.
const _appVersion = '1.0.0';

enum _SettingsSection {
  recovery,
  space,
  syncDevices,
  engineAccount,
  appLock,
  files,
  syncTiming,
  appearance,
  notifications,
  background,
  advanced,
  drive,
  about,
  session,
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _showHowItWorks = false;
  bool _showPrivacy = false;
  final Map<_SettingsSection, GlobalKey> _sectionKeys = {};
  _SettingsSection _section = _SettingsSection.recovery;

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

  Future<void> _runMirroredSync() async {
    if (ref
        .read(registeredActivityJobsProvider)
        .any((job) => job.id == syncingSettingsJobId)) {
      return;
    }
    await ref.read(settingsSyncJobProvider.notifier).run();
    if (!mounted) return;
    ref.invalidate(syncPreferencesControllerProvider);
    ref.invalidate(appearanceSettingsControllerProvider);
    ref.invalidate(globalBackupDefaultsProvider);
    ref.invalidate(repositoriesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final appearanceAsync = ref.watch(appearanceSettingsControllerProvider);
    final appearance =
        appearanceAsync.asData?.value ?? AppearanceSettings.defaults;
    final serverUrlAsync = ref.watch(syncServerUrlProvider);
    final defaultsAsync = ref.watch(globalBackupDefaultsProvider);
    final accountStatus = ref.watch(engineAccountStatusProvider).asData?.value;
    final signingOut = ref.watch(pendingSignOutProvider);
    final hasAccount = (accountStatus?.signedIn ?? false) && !signingOut;
    final email = hasAccount && accountStatus != null
        ? accountStatus.email
        : null;
    final spaceId = ref.watch(activeSpaceProvider);
    final workspaces =
        ref.watch(accountWorkspacesProvider).asData?.value ??
        const <AccountWorkspace>[];
    AccountWorkspace? currentSpace;
    for (final workspace in workspaces) {
      if (workspace.id == spaceId) currentSpace = workspace;
    }
    final notifications = ref.read(localNotificationServiceProvider);
    final notificationPermission = notifications.isSupported
        ? ref.watch(notificationPermissionControllerProvider).value
        : null;
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final twoStepOff =
        hasAccount &&
        ref.watch(accountTwoStepStatusProvider).asData?.value.enabled == false;
    final twoStepBanner = twoStepOff
        ? ToneBanner(
            role: ToneRole.amber,
            title: '2FA is off',
            body: 'Turn it on to protect your account.',
            actionLabel: 'Turn on',
            onAction: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const TwoStepScreen()),
            ),
          )
        : null;

    final engineSignedIn =
        ref.watch(engineAccountStatusProvider).asData?.value.signedIn ?? false;
    final lock = ref.watch(appLockControllerProvider);

    final navItems = <(_SettingsSection, String, String)>[
      (_SettingsSection.space, 'Space', currentSpace?.name ?? 'Personal'),
      (_SettingsSection.recovery, 'Recovery', 'Recovery key'),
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
      if (engineSignedIn)
        (
          _SettingsSection.engineAccount,
          'Devices and alerts',
          'Devices · Alerts',
        ),
      (_SettingsSection.appLock, 'App lock', _appLockLabel(lock.mode)),
      if (!kIsWeb)
        (_SettingsSection.files, 'Files', 'Offline space · Search index'),
      (_SettingsSection.appearance, 'Appearance', 'System · Light · Dark'),
      if (notifications.isSupported)
        (
          _SettingsSection.notifications,
          'Notifications',
          'Backup notifications',
        ),
      if (isDesktopPlatform())
        (
          _SettingsSection.background,
          'In the background',
          'Keep running · Start at login',
        ),
      (
        _SettingsSection.advanced,
        'Advanced',
        'Default backup compression · Browse cache',
      ),
      if (isDesktopPlatform())
        (
          _SettingsSection.drive,
          'Drive',
          'Network drive for Finder and Explorer',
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
      activeSection = _SettingsSection.recovery;
    }

    final sections = <(_SettingsSection, Widget)>[
      (_SettingsSection.space, _spaceGroup(context, currentSpace)),
      (_SettingsSection.recovery, _recoveryGroup(context)),
      (
        _SettingsSection.syncDevices,
        _syncDevicesGroup(
          context,
          email,
          serverUrlAsync,
          twoStepOff: twoStepOff,
        ),
      ),
      if (hasAccount)
        (
          _SettingsSection.syncTiming,
          _syncTimingSection(context, hasAccount: hasAccount),
        ),
      if (engineSignedIn)
        (_SettingsSection.engineAccount, _engineAccountGroup(context)),
      (_SettingsSection.appLock, _appLockGroup(context, lock.mode)),
      if (!kIsWeb) (_SettingsSection.files, _filesGroup(context)),
      (_SettingsSection.appearance, _appearanceGroup(context, appearance)),
      if (notifications.isSupported)
        (
          _SettingsSection.notifications,
          _notificationsGroup(context, notificationPermission),
        ),
      if (isDesktopPlatform())
        (
          _SettingsSection.background,
          DesktopBackgroundSection(rowHeight: _rowHeight(context)),
        ),
      (_SettingsSection.advanced, _advancedSection(context, defaultsAsync)),
      if (isDesktopPlatform())
        (_SettingsSection.drive, const DriveSettingsSection()),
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

    final header = Semantics(
      header: true,
      child: Text(
        'Settings',
        style: wide
            ? context.tonePushedTitle.copyWith(
                fontSize: 30,
                height: 32 / 30,
                letterSpacing: -1.0,
              )
            : context.toneTabTitle,
      ),
    );

    final inlineIds = <String>[
      if (ref
          .watch(registeredActivityJobsProvider)
          .any((job) => job.id == syncingSettingsJobId))
        syncingSettingsJobId,
    ];

    final Widget page;
    if (wide) {
      page = QuietPage(
        maxWidth: 1112,
        vertical: 40,
        scrollable: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            const SizedBox(height: 23),
            if (twoStepBanner != null) ...[
              twoStepBanner,
              const SizedBox(height: 24),
            ],
            Expanded(child: body),
          ],
        ),
      );
    } else {
      page = QuietPage(
        maxWidth: 720,
        vertical: 56,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 2),
            header,
            const SizedBox(height: 42),
            if (twoStepBanner != null) ...[
              twoStepBanner,
              const SizedBox(height: 24),
            ],
            body,
            const SizedBox(height: 48),
          ],
        ),
      );
    }
    return InlineJobRegistration(jobIds: inlineIds, child: page);
  }

  Widget _buildNav(
    BuildContext context,
    List<(_SettingsSection, String, String)> items, {
    required _SettingsSection active,
    required ValueChanged<_SettingsSection> onSelect,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Sections'),
        ToneGroupCard(
          children: [
            for (final item in items)
              _NavRow(
                title: item.$2,
                subtitle: item.$3,
                selected: item.$1 == active,
                onTap: () => onSelect(item.$1),
              ),
          ],
        ),
      ],
    );
  }

  double _rowHeight(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 1000 ? 56.0 : 64.0;

  Widget _spaceGroup(BuildContext context, AccountWorkspace? space) {
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'Space',
      children: [
        ToneListRow(
          key: const ValueKey('settings.space'),
          title: space?.name ?? 'Personal',
          subtitle: space == null
              ? 'Your own backups and devices'
              : _spaceSubtitle(space),
          minHeight: rowH,
          onTap: () => showSpaceSwitcherSheet(context),
        ),
        if (space != null) ...[
          ToneListRow(
            title: 'Members',
            subtitle: 'People, invites and approvals',
            minHeight: rowH,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MembersScreen(workspaceId: space.id),
              ),
            ),
          ),
          ToneListRow(
            title: 'Workspace',
            subtitle: 'Leave or delete',
            minHeight: rowH,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WorkspacePage(workspaceId: space.id),
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _spaceSubtitle(AccountWorkspace space) {
    if (space.pendingApproval) return 'Waiting for approval';
    if (space.waitingForTeam) return 'Waiting for your team';
    return space.roleName;
  }

  Widget _recoveryGroup(BuildContext context) {
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'Recovery',
      children: [
        ToneListRow(
          title: 'Recovery key',
          subtitle: 'Renew the key that opens your backups on a new device',
          minHeight: rowH,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const RecoveryKeySettingsScreen(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _syncDevicesGroup(
    BuildContext context,
    String? email,
    AsyncValue<String> serverUrlAsync, {
    required bool twoStepOff,
  }) {
    final rowH = _rowHeight(context);
    final wideSettings = MediaQuery.sizeOf(context).width >= 1000;
    if (email == null) {
      void openSignIn() {
        // Signing in is a full-screen flow; keep it above the tab bar.
        Navigator.of(
          context,
          rootNavigator: true,
        ).push(MaterialPageRoute(builder: (context) => const SignInScreen()));
      }

      return ToneGroup(
        label: 'Sync across devices',
        children: [
          if (wideSettings)
            ToneListRow(
              key: AppTestKeys.account,
              title: 'Sign in to sync',
              subtitle: 'Optional. Same settings and locations on all devices.',
              minHeight: 80,
              onTap: openSignIn,
            )
          else
            _SignInToSyncRow(key: AppTestKeys.account, onTap: openSignIn),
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
        ToneListRow(
          title: email,
          trailingChevron: false,
          minHeight: rowH,
          trailing: twoStepOff ? const _TwoStepOffDot() : null,
        ),
        ToneListRow(
          title: 'Sync server',
          subtitle: switch (serverUrlAsync) {
            AsyncData(:final value) => value,
            AsyncError() => 'Sync server is unavailable.',
            _ => 'Loading sync server…',
          },
          trailingChevron: false,
          minHeight: rowH,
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
          subtitle: 'Two-step verification, password and account deletion',
          minHeight: rowH,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const SecurityScreen()),
          ),
        ),
      ],
    );
  }

  Widget _engineAccountGroup(BuildContext context) {
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'Devices and alerts',
      children: [
        ToneListRow(
          title: 'Devices',
          subtitle: 'Where your account is signed in',
          minHeight: rowH,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const DevicesScreen()),
          ),
        ),
        ToneListRow(
          title: 'Alerts',
          subtitle: 'Security events for your account',
          minHeight: rowH,
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const AlertsScreen())),
        ),
      ],
    );
  }

  Widget _filesGroup(BuildContext context) {
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'Files',
      children: [
        ToneListRow(
          title: 'Offline space',
          subtitle: 'Limit the space kept files use on this device',
          minHeight: rowH,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const OfflineSpaceScreen()),
          ),
        ),
        ToneListRow(
          title: 'Search index',
          subtitle: 'Names only, stored on this device',
          minHeight: rowH,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const SearchIndexScreen()),
          ),
        ),
      ],
    );
  }

  Widget _appLockGroup(BuildContext context, AppLockMode mode) {
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'App lock',
      children: [
        ToneListRow(
          title: 'App lock',
          subtitle: _appLockLabel(mode),
          minHeight: rowH,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const AppLockSettingsScreen(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _appearanceGroup(BuildContext context, AppearanceSettings appearance) {
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'Appearance',
      children: [
        for (final mode in ThemeMode.values)
          ToneListRow(
            title: _themeModeLabel(mode),
            trailingChevron: false,
            minHeight: rowH,
            trailing: appearance.themeMode == mode
                ? Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: QuietGlyph(
                      'check',
                      size: 16,
                      color: context.mono.ink,
                    ),
                  )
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
    NotificationPermissionStatus? statusOrNull,
  ) {
    final rowH = _rowHeight(context);
    final status =
        statusOrNull ?? const NotificationPermissionStatus.notAsked();
    final action = status.actionLabel;
    VoidCallback? onTap;
    if (status.state == NotificationPermissionState.notAsked) {
      onTap = () => ref
          .read(notificationPermissionControllerProvider.notifier)
          .requestPermission();
    } else if (status.opensSettings) {
      onTap = () => ref
          .read(notificationPermissionControllerProvider.notifier)
          .openSettings();
    }
    return ToneGroup(
      label: 'Notifications',
      children: [
        ToneListRow(
          title: NotificationPermissionStatus.rowTitle,
          subtitle: status.rowSubtitle,
          minHeight: rowH,
          trailingChevron: false,
          trailing: action == null
              ? null
              : SizedBox(
                  width: 116,
                  child: Text(
                    action.toUpperCase(),
                    textAlign: TextAlign.right,
                    style: context.toneButtonLabel.copyWith(
                      fontSize: 11,
                      color: ToneRole.device.accent(
                        Theme.of(context).brightness,
                      ),
                    ),
                  ),
                ),
          trailingGap: 8,
          onTap: onTap,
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
    final rowH = _rowHeight(context);
    final children = <Widget>[
      ToneListRow(
        title: 'Default backup compression',
        subtitle: '${backupCompressionLabel(compression)} for new backups.',
        minHeight: rowH,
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
            minHeight: rowH,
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
        loading: () => const [
          Padding(
            padding: EdgeInsets.symmetric(vertical: 24, horizontal: 16),
            child: ToneProgressBar(
              indeterminate: true,
              role: ToneRole.device,
              height: 4,
              semanticLabel: 'Loading browse cache settings',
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
      if (bundledCommandLineTool case final tool?)
        CommandLineRow(tool: tool, minHeight: rowH),
    ];
    return ToneGroup(label: 'Advanced', children: children);
  }

  Widget _syncTimingSection(BuildContext context, {required bool hasAccount}) {
    final syncPreferencesAsync = ref.watch(syncPreferencesControllerProvider);
    final conflictCountAsync = ref.watch(totalSyncConflictCountProvider);
    final syncing = ref
        .watch(registeredActivityJobsProvider)
        .any((job) => job.id == syncingSettingsJobId);

    return syncPreferencesAsync.when(
      data: (settings) {
        final notifier = ref.read(syncPreferencesControllerProvider.notifier);

        Future<void> update(
          SyncPreferences Function(SyncPreferences current) transform,
        ) {
          return notifier.updateWith(transform);
        }

        final rowH = _rowHeight(context);
        return ToneGroup(
          label: 'When Syncter syncs',
          children: [
            _toggleRow(
              title: 'Sync on app launch',
              value: settings.syncOnLaunch,
              minHeight: rowH,
              onChanged: (value) =>
                  update((current) => current.copyWith(syncOnLaunch: value)),
            ),
            _toggleRow(
              title: 'Sync when you return to Syncter',
              value: settings.syncOnResume,
              minHeight: rowH,
              onChanged: (value) =>
                  update((current) => current.copyWith(syncOnResume: value)),
            ),
            _toggleRow(
              title: 'Sync after backup completes',
              value: settings.syncAfterBackup,
              minHeight: rowH,
              onChanged: (value) =>
                  update((current) => current.copyWith(syncAfterBackup: value)),
            ),
            _toggleRow(
              title: 'Sync after storage changes',
              value: settings.syncOnConfigurationChange,
              minHeight: rowH,
              onChanged: (value) => update(
                (current) => current.copyWith(syncOnConfigurationChange: value),
              ),
            ),
            _toggleRow(
              title: 'Sync on a schedule',
              value: settings.periodicSyncEnabled,
              minHeight: rowH,
              onChanged: (value) => update(
                (current) => current.copyWith(periodicSyncEnabled: value),
              ),
            ),
            if (settings.periodicSyncEnabled)
              ToneListRow(
                title: 'Sync interval',
                trailingChevron: false,
                minHeight: rowH,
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
            ToneListRow(
              title: 'Sync now',
              subtitle: syncing
                  ? 'Syncing…'
                  : hasAccount
                  ? null
                  : 'Sign in first.',
              trailingChevron: false,
              minHeight: rowH,
              progress: syncing ? 0.35 : null,
              progressRole: ToneRole.violet,
              onTap: hasAccount && !syncing ? _runMirroredSync : null,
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
              minHeight: rowH,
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
    double? minHeight,
  }) {
    return ToneListRow(
      title: title,
      subtitle: description,
      trailingChevron: false,
      minHeight: minHeight ?? 64,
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
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'About & help',
      children: [
        ToneListRow(
          title: 'Syncter',
          subtitle: 'Version $_appVersion',
          trailingChevron: false,
          minHeight: rowH,
        ),
        ToneListRow(
          title: 'How Syncter works',
          trailingChevron: false,
          minHeight: rowH,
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
          minHeight: rowH,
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
    final rowH = _rowHeight(context);
    return ToneGroup(
      label: 'Session',
      children: [
        ToneListRow(
          title: 'Sign out',
          leading: const ToneRowGlyph('log-out', danger: true),
          trailingChevron: false,
          minHeight: rowH,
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
                  const SizedBox(height: 2),
                  ToneButton(
                    label: 'Save',
                    onPressed: saving ? null : save,
                    loading: saving,
                    expand: true,
                  ),
                  const SizedBox(height: 8),
                  ToneSheetGhostButton(
                    label: 'Cancel',
                    onPressed: saving
                        ? null
                        : () => Navigator.of(sheetContext).pop(),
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
    var saving = false;
    String? saveError;
    await showToneSheet<void>(
      context,
      title: 'Default backup compression',
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          Future<void> save() async {
            if (saving) return;
            setSheetState(() {
              saving = true;
              saveError = null;
            });
            try {
              await ref
                  .read(backupDefaultsServiceProvider)
                  .setGlobalCompression(selected);
              if (sheetContext.mounted) Navigator.of(sheetContext).pop();
              if (mounted) ref.invalidate(globalBackupDefaultsProvider);
            } on Object catch (error) {
              if (!sheetContext.mounted) return;
              setSheetState(() {
                saving = false;
                saveError = uiErrorMessage(
                  error,
                  fallback: 'Could not save the compression setting. Please try again.',
                );
              });
            }
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ToneGroupCard(
                children: [
                  for (var i = 0; i < backupCompressionModes.length; i++)
                    ToneListRow(
                      title: backupCompressionLabel(backupCompressionModes[i]),
                      minHeight: 52,
                      padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
                      trailingChevron: false,
                      titleWeight: FontWeight.w500,
                      trailing: selected == backupCompressionModes[i]
                          ? Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: QuietGlyph(
                                'check',
                                size: 16,
                                color: context.mono.ink,
                              ),
                            )
                          : null,
                      onTap: saving
                          ? null
                          : () => setSheetState(
                              () => selected = backupCompressionModes[i],
                            ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                _compressionDescription(selected),
                style: context.toneBody.copyWith(height: 18 / 13.5),
              ),
              if (saveError != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    saveError!,
                    style: context.toneBody.copyWith(
                      fontSize: 13,
                      height: 18 / 13,
                      color: ToneRole.rose.accent(Theme.of(context).brightness),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ToneButton(
                label: 'Save',
                expand: true,
                loading: saving,
                onPressed: saving ? null : save,
              ),
              const SizedBox(height: 8),
              ToneSheetGhostButton(
                label: 'Cancel',
                onPressed: saving
                    ? null
                    : () => Navigator.of(sheetContext).pop(),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showMemoryCapSheet(
    BuildContext context,
    WidgetRef ref,
    int currentCap,
  ) async {
    final controller = TextEditingController(text: currentCap.toString());
    var saving = false;
    String? fieldError;
    String? saveError;
    await showToneSheet<void>(
      context,
      title: 'Browse cache',
      subtitle:
          'Syncter can keep recently viewed folders in memory so repeat '
          'browsing is faster. Higher limits use more memory but reduce '
          'loading.',
      builder: (sheetContext) => ToneSheetControllerOwner(
        controller: controller,
        child: StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            Future<void> save() async {
              if (saving) return;
              final val = int.tryParse(controller.text.trim());
              if (val == null || val <= 0) {
                setSheetState(() {
                  fieldError = 'Enter a number greater than 0.';
                  saveError = null;
                });
                return;
              }
              setSheetState(() {
                saving = true;
                fieldError = null;
                saveError = null;
              });
              try {
                await ref
                    .read(backupDefaultsServiceProvider)
                    .setBrowseCacheMemoryCap(val);
                if (!sheetContext.mounted) return;
                ref.invalidate(globalBackupDefaultsProvider);
                Navigator.of(sheetContext).pop();
              } on Object catch (error) {
                if (!sheetContext.mounted) return;
                setSheetState(() {
                  saving = false;
                  saveError = uiErrorMessage(
                    error,
                    fallback:
                        'Could not save the memory limit. Please try again.',
                  );
                });
              }
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ToneField(
                  controller: controller,
                  label: 'Memory limit',
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textInputAction: TextInputAction.done,
                  enabled: !saving,
                  errorText: fieldError,
                  trailing: Padding(
                    padding: const EdgeInsets.only(right: 9),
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
                  onFieldSubmitted: (_) => save(),
                ),
                if (saveError != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      saveError!,
                      style: context.toneBody.copyWith(
                        fontSize: 13,
                        height: 18 / 13,
                        color: ToneRole.rose.accent(
                          Theme.of(context).brightness,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                ToneButton(
                  label: 'Save',
                  expand: true,
                  loading: saving,
                  onPressed: saving ? null : save,
                ),
                const SizedBox(height: 8),
                ToneSheetGhostButton(
                  label: 'Cancel',
                  onPressed: saving
                      ? null
                      : () => Navigator.of(sheetContext).pop(),
                ),
              ],
            );
          },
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

/// Phone signed-out row: the designs place the two-line copy 31 px into a
/// 100 px row (the wrapped subtitle is not part of the centring).
class _SignInToSyncRow extends StatelessWidget {
  const _SignInToSyncRow({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return semanticsTappable(
      onTap: onTap,
      label:
          'Sign in to sync. Optional. Same settings and locations on all '
          'devices.',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 100),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 31, 16, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Sign in to sync',
                      style: context.toneRowTitle.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Optional. Same settings and locations on all devices.',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: context.toneBody.copyWith(
                        fontSize: 12.5,
                        height: 17 / 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              QuietGlyph('chevron-right', size: 16, color: mono.faint),
            ],
          ),
        ),
      ),
    );
  }
}

Widget semanticsTappable({
  required VoidCallback onTap,
  required String label,
  required Widget child,
}) {
  return MergeSemantics(
    child: Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(onTap: onTap, child: child),
    ),
  );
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
    final content = SizedBox(
      height: 64,
      child: Stack(
        children: [
          if (selected)
            Positioned(
              left: 8,
              right: 8,
              top: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: mono.tabActive,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: context.toneRowTitle.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneCaption.copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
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

String _appLockLabel(AppLockMode mode) {
  return switch (mode) {
    AppLockMode.off => 'Off',
    AppLockMode.biometric => 'Biometrics',
    AppLockMode.pin => 'App PIN',
    AppLockMode.password => 'App password',
  };
}

/// Warning dot on the account row while two-step verification is off.
class _TwoStepOffDot extends StatelessWidget {
  const _TwoStepOffDot();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Two-factor authentication is off',
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: ToneRole.amber.accent(Theme.of(context).brightness),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
