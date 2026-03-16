import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'core/notifications/local_notification_service.dart';
import 'features/backup/application/backup_queue_controller.dart';
import 'features/dashboard/presentation/dashboard_screen.dart';
import 'features/setup/presentation/setup_screen.dart';
import 'features/dashboard/data/repository_config_service.dart';

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Restic Client',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB), // Modern Blue
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        textTheme: GoogleFonts.interTextTheme(),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
        textTheme: GoogleFonts.interTextTheme(ThemeData.dark().textTheme),
      ),
      themeMode: ThemeMode.system,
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
    if (_hasRepos == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_hasRepos == false) {
      return const SetupScreen();
    }

    return const DashboardScreen();
  }
}
