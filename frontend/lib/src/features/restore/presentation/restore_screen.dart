import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../application/restore_controller.dart';

class RestoreScreen extends ConsumerStatefulWidget {
  const RestoreScreen({super.key});

  @override
  ConsumerState<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends ConsumerState<RestoreScreen> {
  final _formKey = GlobalKey<FormState>();
  String? _selectedSnapshotId;
  final _destController = TextEditingController();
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

  Future<void> _pickDest() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select restore destination',
    );
    if (dir != null && mounted) setState(() => _destController.text = dir);
  }

  Future<void> _submit() async {
    if (_formKey.currentState!.validate() && _selectedSnapshotId != null) {
      await ref.read(restoreControllerProvider.notifier).performRestore(
            _selectedSnapshotId!,
            _destController.text,
            _passwordController.text,
          );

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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a snapshot')),
      );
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
    final isLoading = state.isLoading;
    final snapshotsAsync = ref.watch(availableSnapshotsProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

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
                  gradient: LinearGradient(
                    colors: [
                      colorScheme.tertiary.withValues(alpha: 0.1),
                      colorScheme.primary.withValues(alpha: 0.05),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(Icons.restore_rounded,
                        size: 36, color: colorScheme.tertiary),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Restore Files',
                              style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(
                            'Select a snapshot and choose where to restore.',
                            style: TextStyle(
                              color: colorScheme.onSurface.withValues(alpha: 0.6),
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
                  color: colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Error loading snapshots: $err',
                      style: TextStyle(color: colorScheme.onErrorContainer),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Destination Path
              TextFormField(
                controller: _destController,
                readOnly: true,
                onTap: isLoading ? null : _pickDest,
                decoration: InputDecoration(
                  labelText: 'Destination Folder',
                  hintText: 'Tap to choose destination…',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  prefixIcon: const Icon(Icons.folder_open_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.drive_folder_upload_rounded),
                    tooltip: 'Browse',
                    onPressed: isLoading ? null : _pickDest,
                  ),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please choose a destination';
                  }
                  return null;
                },
              ),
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
                    icon: Icon(_obscurePassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined),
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

              // Submit
              FilledButton.icon(
                onPressed: isLoading ? null : _submit,
                icon: isLoading
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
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
