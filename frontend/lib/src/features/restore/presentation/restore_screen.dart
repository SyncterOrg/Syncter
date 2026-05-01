import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/transfer_formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/extract_progress.dart';
import '../../dashboard/domain/repository_config.dart';
import '../application/restore_controller.dart';

class RestoreScreen extends ConsumerStatefulWidget {
  final RepositoryConfig? repository;

  const RestoreScreen({super.key, this.repository});

  @override
  ConsumerState<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends ConsumerState<RestoreScreen> {
  final _formKey = GlobalKey<FormState>();
  String? _selectedSnapshotId;
  final _destController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  RepositoryConfig? _resolvedRepository;

  @override
  void initState() {
    super.initState();
    _prefillPassword();
  }

  Future<void> _prefillPassword() async {
    final repository =
        widget.repository ??
        await ref.read(repositoryConfigServiceProvider).getSelectedRepository();
    if (!mounted || repository == null) return;

    setState(() {
      _resolvedRepository = repository;
      if (_passwordController.text.isEmpty) {
        _passwordController.text = repository.password;
      }
    });
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    ref.invalidate(availableSnapshotsProvider);
  }

  Future<RepositoryConfig?> _getActiveRepository() async {
    if (_resolvedRepository != null) return _resolvedRepository;
    final repository =
        widget.repository ??
        await ref.read(repositoryConfigServiceProvider).getSelectedRepository();
    if (mounted && repository != null) {
      setState(() => _resolvedRepository = repository);
    }
    return repository;
  }

  Future<void> _pickDest() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select restore destination',
    );
    if (dir != null && mounted) setState(() => _destController.text = dir);
  }

  Widget _destinationPickerField(bool isLoading) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: isLoading ? null : _pickDest,
          borderRadius: BorderRadius.circular(12),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: 'Destination Folder',
              hintText: 'Tap to choose destination…',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              prefixIcon: const Icon(Icons.folder_open_rounded),
              suffixIcon: const Icon(Icons.drive_folder_upload_rounded),
            ),
            child: Text(
              _destController.text.trim().isEmpty
                  ? 'Tap to choose destination…'
                  : _destController.text.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _destController.text.trim().isEmpty
                    ? cs.onSurface.withValues(alpha: appTheme.mutedLow)
                    : cs.onSurface,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: _destController,
          enabled: !isLoading,
          decoration: InputDecoration(
            labelText: 'Destination Folder (manual path)',
            hintText: '/path/to/restore/location',
            helperText:
                'Use the picker above for folders, or type a destination path here.',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            prefixIcon: const Icon(Icons.edit_location_alt_rounded),
          ),
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Please choose a destination';
            }
            return null;
          },
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_formKey.currentState!.validate() && _selectedSnapshotId != null) {
      final repository = await _getActiveRepository();
      if (repository == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No repository configured')),
        );
        return;
      }

      await ref
          .read(repositoryConfigServiceProvider)
          .setSelectedRepositoryId(repository.id);
      ref.invalidate(availableSnapshotsProvider);

      final progressController = ref.read(
        extractProgressControllerProvider.notifier,
      );
      progressController.startPolling();
      try {
        await ref
            .read(restoreControllerProvider.notifier)
            .performRestore(
              _selectedSnapshotId!,
              _destController.text,
              _passwordController.text,
            );
      } finally {
        progressController.stopPolling();
      }

      if (mounted && ref.read(restoreControllerProvider).hasError == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Row(
              children: [
                Icon(Icons.check_circle, color: Colors.white),
                SizedBox(width: 8),
                Text('Restore completed successfully!'),
              ],
            ),
          ),
        );
        Navigator.of(context).pop();
      }
    } else if (_selectedSnapshotId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please select a snapshot')));
    }
  }

  @override
  void dispose() {
    _destController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(restoreControllerProvider);
    final progress = ref.watch(extractProgressControllerProvider);
    final transferSpeed = ref.watch(extractTransferSpeedProvider);
    final isLoading = state.isLoading;
    final snapshotsAsync = ref.watch(availableSnapshotsProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final appTheme = context.appTheme;

    ref.listen<AsyncValue>(restoreControllerProvider, (prev, next) {
      if (next.hasError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${next.error}'),
            backgroundColor: colorScheme.error,
          ),
        );
      }
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Restore Snapshot')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: appTheme.heroGradient,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.restore_rounded,
                      size: 36,
                      color: colorScheme.tertiary,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Restore Files',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _resolvedRepository == null
                                ? 'Select a snapshot and choose where to restore.'
                                : 'Repository: ${_resolvedRepository!.name}',
                            style: TextStyle(
                              color: colorScheme.onSurface.withValues(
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
              ),
              const SizedBox(height: 24),

              // Snapshot Selector
              snapshotsAsync.when(
                data: (snapshots) => DropdownButtonFormField<String>(
                  initialValue: _selectedSnapshotId,
                  decoration: InputDecoration(
                    labelText: 'Select Snapshot',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    prefixIcon: const Icon(Icons.camera_alt_rounded),
                  ),
                  items: snapshots.map((id) {
                    return DropdownMenuItem(
                      value: id,
                      child: Text(
                        id.length > 12 ? '${id.substring(0, 12)}...' : id,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: (val) {
                    setState(() {
                      _selectedSnapshotId = val;
                    });
                  },
                ),
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(),
                ),
                error: (err, stack) => Card(
                  color: appTheme.dangerSurface,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Error loading snapshots: $err',
                      style: TextStyle(color: appTheme.danger),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Destination Path
              _destinationPickerField(isLoading),
              const SizedBox(height: 16),

              // Password
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: 'Repository Password',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                    onPressed: () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
                  ),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter the password';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 32),

              if (isLoading) ...[
                _RestoreProgressCard(
                  progress: progress,
                  transferSpeed: transferSpeed,
                ),
                const SizedBox(height: 20),
              ],

              // Submit
              FilledButton.icon(
                onPressed: isLoading ? null : _submit,
                icon: isLoading
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.download_rounded),
                label: Text(isLoading ? 'Restoring...' : 'Start Restore'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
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

class _RestoreProgressCard extends StatelessWidget {
  final ExtractProgress progress;
  final double transferSpeed;

  const _RestoreProgressCard({
    required this.progress,
    required this.transferSpeed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final summaryParts = <String>[];

    if (progress.bytesTotal > 0) {
      summaryParts.add(
        '${TransferFormatters.formatBytes(progress.bytesWritten)} / ${TransferFormatters.formatBytes(progress.bytesTotal)}',
      );
    } else if (progress.bytesWritten > 0) {
      summaryParts.add(TransferFormatters.formatBytes(progress.bytesWritten));
    }
    if (progress.filesTotal > 0) {
      summaryParts.add(
        '${progress.filesFinished}/${progress.filesTotal} files',
      );
    }
    if (transferSpeed > 0) {
      summaryParts.add(TransferFormatters.formatRate(transferSpeed));
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Restore Progress',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            progress.bytesTotal > 0
                ? '${TransferFormatters.formatPercent(progress.fraction)} complete'
                : 'Preparing restore...',
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.68),
            ),
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: progress.bytesTotal > 0 ? progress.fraction : null,
            minHeight: 8,
            borderRadius: BorderRadius.circular(999),
          ),
          if (summaryParts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              summaryParts.join(' • '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.72),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
