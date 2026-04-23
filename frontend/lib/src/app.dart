import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/notifications/local_notification_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/appearance_settings.dart';
import 'features/backup/application/backup_queue_controller.dart';
import 'features/dashboard/presentation/dashboard_screen.dart';
import 'features/setup/presentation/setup_screen.dart';
import 'features/setup/application/oauth_controller.dart';
import 'features/dashboard/data/repository_config_service.dart';

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceAsync = kIsWeb
        ? const AsyncData(AppearanceSettings.defaults)
        : ref.watch(appearanceSettingsControllerProvider);
    final appearance =
        appearanceAsync.asData?.value ?? AppearanceSettings.defaults;
    final preset = AppThemeCatalog.resolve(appearance.presetId);

    return MaterialApp(
      title: 'Restic Client',
      theme: AppThemeBuilder.build(
        preset: preset,
        brightness: Brightness.light,
      ),
      darkTheme: AppThemeBuilder.build(
        preset: preset,
        brightness: Brightness.dark,
      ),
      themeMode: appearance.themeMode,
      home: const AppRoot(),
    );
  }
}

class AppRoot extends ConsumerStatefulWidget {
  const AppRoot({super.key});

  @override
  ConsumerState<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends ConsumerState<AppRoot> {
  bool? _hasRepos;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeServices());
    _checkRepos();
  }

  Future<void> _initializeServices() async {
    ref.read(backupQueueControllerProvider.notifier);
    await ref.read(localNotificationServiceProvider).ensureInitialized();
  }

  Future<void> _checkRepos() async {
    final hasRepos = await ref
        .read(repositoryConfigServiceProvider)
        .hasRepositories();
    if (mounted) {
      setState(() {
        _hasRepos = hasRepos;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final oauthAsync = ref.watch(oAuthControllerProvider);
    final oauthState =
        oauthAsync.value ??
        const OAuthProgressState.idle();

    if (oauthAsync.hasError || oauthState.step != OAuthStep.idle) {
      return const SetupScreen();
    }

    if (_hasRepos == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_hasRepos == false) {
      return const SetupScreen();
    }

    return const DashboardScreen();
  }
}
