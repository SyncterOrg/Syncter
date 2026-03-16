import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/ffi/repository.dart';
import '../../dashboard/application/dashboard_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../application/backup_controller.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _sourceController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _prefillPassword();
  }

  Future<void> _prefillPassword() async {
    final repos = await ref
        .read(repositoryConfigServiceProvider)
        .getRepositories();
    if (mounted && repos.isNotEmpty && _passwordController.text.isEmpty) {
      setState(() => _passwordController.text = repos.first.password);
    }
  }

  @override
  void dispose() {
    _sourceController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _pickSource() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select folder to back up',
    );
    if (dir != null && mounted) setState(() => _sourceController.text = dir);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    await ref
        .read(backupControllerProvider.notifier)
        .performBackup(_sourceController.text, _passwordController.text);

    if (!mounted) return;
    final current = ref.read(backupControllerProvider);
    if (current.hasError) {
      if (_isNotInitializedError(current.error)) {
        // Repo was never initialized — don't ask for password, show setup hint.
        // The error card already shows the message; nothing extra needed.
        return;
      }
      if (_isPasswordError(current.error)) {
        // Reset so the error card never flashes, then show retry dialog.
        ref.read(backupControllerProvider.notifier).reset();
        await _showPasswordRetryDialog();
      }
    }
  }

  bool _isNotInitializedError(Object? error) {
    if (error is FfiException) {
      return error.code == 'NOT_INITIALIZED' ||
          error.message.toLowerCase().contains('not initialized');
    }
    return false;
  }

  bool _isPasswordError(Object? error) {
    if (error is! FfiException) return false;
    final msg = error.message.toLowerCase();
    return msg.contains('invalid password') ||
        msg.contains('wrong password') ||
        msg.contains('no key found');
  }

  Future<void> _showPasswordRetryDialog() async {
    final ctrl = TextEditingController();
    bool obscure = true;

    final newPwd = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setSt) {
          final cs = Theme.of(dCtx).colorScheme;
          return AlertDialog(
            icon: Icon(Icons.lock_reset_rounded,
                size: 32, color: cs.error),
            title: const Text('Wrong Password'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'The password you entered is incorrect. '
                  'Please enter the correct repository password and try again.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: ctrl,
                  obscureText: obscure,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (v) {
                    if (v.trim().isNotEmpty) Navigator.pop(dCtx, v.trim());
                  },
                  decoration: InputDecoration(
                    labelText: 'Repository Password',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(obscure
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined),
                      onPressed: () => setSt(() => obscure = !obscure),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final v = ctrl.text.trim();
                  if (v.isNotEmpty) Navigator.pop(dCtx, v);
                },
                child: const Text('Retry'),
              ),
            ],
          );
        },
      ),
    );

    ctrl.dispose();

    if (newPwd != null && mounted) {
      _passwordController.text = newPwd;
      await _submit(); // re-run with the new password; will re-show dialog if still wrong
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(backupControllerProvider);
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    // Navigate away on success
    ref.listen<AsyncValue<BackupState>>(backupControllerProvider, (_, next) {
      if (next.value?.step == BackupStep.done) {
        // Invalidate dashboard so snapshot list refreshes when we pop back.
        ref.invalidate(dashboardControllerProvider);
        final id = next.value?.snapshotId ?? '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    id.isNotEmpty
                        ? 'Backup complete — snapshot ${id.substring(0, 8)}…'
                        : 'Backup completed successfully',
                  ),
                ),
              ],
            ),
          ),
        );
        Navigator.of(context).pop();
      }
    });

    final isLoading = state.isLoading ||
        (state.value?.step == BackupStep.connecting ||
            state.value?.step == BackupStep.archiving);
    final backupStep = state.value?.step ?? BackupStep.idle;
    final error = state.error;

    return Scaffold(
      appBar: AppBar(title: const Text('New Backup')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header ────────────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      cs.primary.withValues(alpha: 0.1),
                      cs.tertiary.withValues(alpha: 0.05),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(Icons.backup_rounded, size: 36, color: cs.primary),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Create Backup',
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(
                            'Select a folder and enter your repository password.',
                            style: TextStyle(
                              color: cs.onSurface.withValues(alpha: 0.6),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // ── Progress indicator ────────────────────────────────────────
              if (isLoading) ...[
                _StepProgress(step: backupStep),
                const SizedBox(height: 20),
              ],

              // ── Error card ────────────────────────────────────────────────
              if (error != null) ...[
                _ErrorCard(error: error),
                const SizedBox(height: 20),
              ],

              // ── Source field ──────────────────────────────────────────────
              TextFormField(
                controller: _sourceController,
                enabled: !isLoading,
                readOnly: true,
                onTap: isLoading ? null : _pickSource,
                decoration: InputDecoration(
                  labelText: 'Source Folder',
                  hintText: 'Tap to choose a folder…',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  prefixIcon: const Icon(Icons.folder_open_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.drive_folder_upload_rounded),
                    tooltip: 'Browse folder',
                    onPressed: isLoading ? null : _pickSource,
                  ),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 16),

              // ── Password field ────────────────────────────────────────────
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                enabled: !isLoading,
                decoration: InputDecoration(
                  labelText: 'Repository Password',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(_obscurePassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 32),

              // ── Submit button ─────────────────────────────────────────────
              FilledButton.icon(
                onPressed: isLoading ? null : _submit,
                icon: isLoading
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.cloud_upload_rounded),
                label: Text(_buttonLabel(backupStep, isLoading)),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _buttonLabel(BackupStep step, bool loading) {
    if (!loading) return 'Start Backup';
    switch (step) {
      case BackupStep.connecting:
        return 'Opening repository…';
      case BackupStep.archiving:
        return 'Backing up…';
      default:
        return 'Working…';
    }
  }
}

// ── Step progress widget ──────────────────────────────────────────────────────

class _StepProgress extends StatelessWidget {
  final BackupStep step;
  const _StepProgress({required this.step});

  @override
  Widget build(BuildContext context) {
    const steps = [BackupStep.connecting, BackupStep.archiving, BackupStep.done];
    const labels = ['Open repository', 'Archive files', 'Done'];
    final cs = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        children: [
          Row(
            children: List.generate(steps.length * 2 - 1, (i) {
              if (i.isOdd) {
                return Expanded(
                  child: Container(
                    height: 2,
                    color: step.index > (i ~/ 2) + 1
                        ? cs.primary
                        : cs.outlineVariant,
                  ),
                );
              }
              final idx = i ~/ 2;
              final active = step == steps[idx];
              final done = step.index > steps[idx].index;
              return Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done
                      ? cs.primary
                      : active
                          ? cs.primaryContainer
                          : cs.surfaceContainerHighest,
                  border: Border.all(
                    color: done || active ? cs.primary : cs.outlineVariant,
                    width: 2,
                  ),
                ),
                child: done
                    ? Icon(Icons.check, size: 14, color: cs.onPrimary)
                    : active
                        ? const Padding(
                            padding: EdgeInsets.all(5),
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
              );
            }),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(labels.length, (i) {
              final active = step == steps[i];
              return Text(
                labels[i],
                style: TextStyle(
                  fontSize: 11,
                  fontWeight:
                      active ? FontWeight.bold : FontWeight.normal,
                  color: active
                      ? cs.primary
                      : cs.onSurface.withValues(alpha: 0.5),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

// ── Error card widget ─────────────────────────────────────────────────────────

class _ErrorCard extends StatelessWidget {
  final Object error;
  const _ErrorCard({required this.error});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isFfi = error is FfiException;
    final code = isFfi ? (error as FfiException).code : null;
    final message = error.toString();

    // For NOT_INITIALIZED show a special actionable card.
    if (code == 'NOT_INITIALIZED' ||
        message.toLowerCase().contains('not initialized')) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.tertiaryContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.tertiary.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline_rounded,
                color: cs.onTertiaryContainer, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Repository not initialized. Go to Setup → Create to '
                'create a new repository at this path first.',
                style: TextStyle(
                    color: cs.onTertiaryContainer, fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.error.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline_rounded, color: cs.error, size: 18),
              const SizedBox(width: 8),
              Text(
                code != null ? 'Error · $code' : 'Error',
                style: TextStyle(
                  color: cs.onErrorContainer,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded, size: 15),
                tooltip: 'Copy error',
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: message)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            message,
            style: TextStyle(
              color: cs.onErrorContainer,
              fontSize: 12,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

