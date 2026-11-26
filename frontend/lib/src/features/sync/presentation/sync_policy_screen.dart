import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../application/sync_job_queue.dart';
import '../data/sync_policy_service.dart';
import '../domain/sync_types.dart';

class SyncPolicyScreen extends ConsumerStatefulWidget {
  final String repositoryId;

  const SyncPolicyScreen({super.key, required this.repositoryId});

  @override
  ConsumerState<SyncPolicyScreen> createState() => _SyncPolicyScreenState();
}

class _SyncPolicyScreenState extends ConsumerState<SyncPolicyScreen> {
  late SyncMode _mode;
  late SyncDirection _direction;
  late SyncTrigger _trigger;
  late ConflictResolution _conflictResolution;
  late RetentionPolicy _retention;
  late bool _deleteAtDest;
  late bool _wifiOnly;
  late bool _batteryAware;
  late bool _chargingOnly;
  final _cronController = TextEditingController();
  final _debounceController = TextEditingController();
  final _keepHourlyController = TextEditingController();
  final _keepDailyController = TextEditingController();
  final _keepWeeklyController = TextEditingController();
  final _keepMonthlyController = TextEditingController();
  final _keepYearlyController = TextEditingController();
  bool _loaded = false;
  bool _loading = true;
  bool _saving = false;
  bool _syncing = false;
  Object? _loadError;
  Object? _saveError;

  @override
  void initState() {
    super.initState();
    _loadPolicy();
  }

  @override
  void dispose() {
    _cronController.dispose();
    _debounceController.dispose();
    _keepHourlyController.dispose();
    _keepDailyController.dispose();
    _keepWeeklyController.dispose();
    _keepMonthlyController.dispose();
    _keepYearlyController.dispose();
    super.dispose();
  }

  Future<void> _loadPolicy() async {
    try {
      final policy = await ref
          .read(syncPolicyServiceProvider)
          .getPolicy(widget.repositoryId);
      if (!mounted) return;
      setState(() {
        _mode = policy.mode;
        _direction = policy.direction;
        _trigger = policy.trigger;
        _conflictResolution = policy.conflictResolution;
        _retention = policy.retention;
        _deleteAtDest = policy.deleteAtDest;
        _wifiOnly = policy.network == NetworkConstraint.wifiOnly;
        _batteryAware = policy.batteryAware;
        _chargingOnly = policy.chargingOnly;
        _cronController.text = policy.cronExpression ?? '';
        _debounceController.text = policy.debounceSeconds.toString();
        _keepHourlyController.text = policy.retention.keepHourly.toString();
        _keepDailyController.text = policy.retention.keepDaily.toString();
        _keepWeeklyController.text = policy.retention.keepWeekly.toString();
        _keepMonthlyController.text = policy.retention.keepMonthly.toString();
        _keepYearlyController.text = policy.retention.keepYearly.toString();
        _loaded = true;
        _loading = false;
        _loadError = null;
      });
    } catch (error) {
      debugPrint('[SyncPolicyScreen] load failed: $error');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error;
      });
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    _loadPolicy();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final policy = SyncPolicy(
        mode: _mode,
        direction: _direction,
        trigger: _trigger,
        cronExpression: _cronController.text.trim().isEmpty
            ? null
            : _cronController.text.trim(),
        debounceSeconds: int.tryParse(_debounceController.text) ?? 60,
        conflictResolution: _conflictResolution,
        retention: RetentionPolicy(
          keepHourly: int.tryParse(_keepHourlyController.text) ?? 24,
          keepDaily: int.tryParse(_keepDailyController.text) ?? 7,
          keepWeekly: int.tryParse(_keepWeeklyController.text) ?? 4,
          keepMonthly: int.tryParse(_keepMonthlyController.text) ?? 6,
          keepYearly: int.tryParse(_keepYearlyController.text) ?? 2,
          autoPrune: _retention.autoPrune,
          autoCheck: _retention.autoCheck,
          checkIntervalHours: _retention.checkIntervalHours,
        ),
        deleteAtDest: _deleteAtDest,
        network: _wifiOnly ? NetworkConstraint.wifiOnly : NetworkConstraint.any,
        batteryAware: _batteryAware,
        chargingOnly: _chargingOnly,
      );
      await ref
          .read(syncPolicyServiceProvider)
          .savePolicy(widget.repositoryId, policy);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Sync policy saved')));
      Navigator.of(context).pop();
    } catch (error) {
      debugPrint('[SyncPolicyScreen] save failed: $error');
      if (!mounted) return;
      setState(() => _saveError = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await ref
          .read(syncJobQueueProvider)
          .triggerManualJob(repositoryId: widget.repositoryId, mode: _mode);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Sync job finished.')));
    } catch (error) {
      debugPrint('[SyncPolicyScreen] sync now failed: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback: 'Could not start the sync. Please try again.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || !_loaded) {
      return QuietPage(
        maxWidth: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            QuietHeader(
              title: 'Sync',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(height: 40),
            if (_loadError != null)
              _buildLoadError(context)
            else
              AccessibleStatus(
                message: 'Loading sync settings',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: 'Loading sync settings',
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Sync',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 44),
          if (_saveError != null) ...[
            _SaveErrorBanner(
              message: uiErrorMessage(
                _saveError!,
                fallback: 'Your changes were not saved. Try again.',
              ),
              onRetry: _saving ? null : _save,
            ),
            const SizedBox(height: 24),
          ],
          const QuietSectionLabel('Sync mode'),
          ..._choiceRows<SyncMode>(
            value: _mode,
            options: const [
              ('Backup', SyncMode.backup, 'Versions'),
              ('One-way', SyncMode.oneWay, 'Mirror files'),
              ('Two-way', SyncMode.twoWay, 'Sync both directions'),
            ],
            onChanged: (value) => setState(() => _mode = value),
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Direction'),
          ..._choiceRows<SyncDirection>(
            value: _direction,
            options: _mode == SyncMode.twoWay
                ? const [
                    (
                      'Local to remote',
                      SyncDirection.localToRemote,
                      'Push changes',
                    ),
                    (
                      'Remote to local',
                      SyncDirection.remoteToLocal,
                      'Pull changes',
                    ),
                    (
                      'Both directions',
                      SyncDirection.bidirectional,
                      'Sync both ways',
                    ),
                  ]
                : const [
                    (
                      'Local to remote',
                      SyncDirection.localToRemote,
                      'Push to remote',
                    ),
                    (
                      'Remote to local',
                      SyncDirection.remoteToLocal,
                      'Pull from remote',
                    ),
                  ],
            onChanged: (value) => setState(() => _direction = value),
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Trigger'),
          ..._choiceRows<SyncTrigger>(
            value: _trigger,
            options: const [
              ('Manual', SyncTrigger.manual, 'Sync when you tap'),
              ('Scheduled', SyncTrigger.scheduled, 'Run on a schedule'),
              (
                'File change',
                SyncTrigger.onFileChange,
                'Run when files change',
              ),
              ('App open', SyncTrigger.onAppOpen, 'Run when the app opens'),
            ],
            onChanged: (value) => setState(() => _trigger = value),
          ),
          if (_trigger == SyncTrigger.scheduled) ...[
            const SizedBox(height: 16),
            _labelledField(
              _cronController,
              'Cron expression',
              hint: '0 */4 * * *',
            ),
          ],
          if (_trigger == SyncTrigger.onFileChange) ...[
            const SizedBox(height: 16),
            _labelledField(
              _debounceController,
              'Debounce (seconds)',
              hint: '60',
              keyboardType: TextInputType.number,
            ),
          ],
          if (_mode == SyncMode.oneWay) ...[
            const SizedBox(height: 16),
            _QuietToggleRow(
              title: 'Delete at destination',
              description:
                  'When off, deleted source files are kept at the destination.',
              value: _deleteAtDest,
              onChanged: (value) => setState(() => _deleteAtDest = value),
            ),
          ],
          if (_mode == SyncMode.twoWay) ...[
            const SizedBox(height: 32),
            const QuietSectionLabel('Conflict resolution'),
            ..._choiceRows<ConflictResolution>(
              value: _conflictResolution,
              options: const [
                ('Newer', ConflictResolution.newer, 'Keep the newer file'),
                ('Local', ConflictResolution.local, 'Local wins'),
                ('Remote', ConflictResolution.remote, 'Remote wins'),
                ('Ask', ConflictResolution.manual, 'Ask each time'),
              ],
              onChanged: (value) => setState(() => _conflictResolution = value),
            ),
          ],
          if (_mode == SyncMode.backup) ...[
            const SizedBox(height: 32),
            const QuietSectionLabel('Retention'),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _numberField(_keepHourlyController, 'Hourly')),
                const SizedBox(width: 16),
                Expanded(child: _numberField(_keepDailyController, 'Daily')),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _numberField(_keepWeeklyController, 'Weekly')),
                const SizedBox(width: 16),
                Expanded(
                  child: _numberField(_keepMonthlyController, 'Monthly'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _numberField(_keepYearlyController, 'Yearly')),
                const SizedBox(width: 16),
                const Expanded(child: SizedBox()),
              ],
            ),
            const SizedBox(height: 16),
            _QuietToggleRow(
              title: 'Clean up old versions after backup',
              value: _retention.autoPrune,
              onChanged: (value) => setState(
                () => _retention = RetentionPolicy(
                  keepHourly: _retention.keepHourly,
                  keepDaily: _retention.keepDaily,
                  keepWeekly: _retention.keepWeekly,
                  keepMonthly: _retention.keepMonthly,
                  keepYearly: _retention.keepYearly,
                  autoPrune: value,
                  autoCheck: _retention.autoCheck,
                  checkIntervalHours: _retention.checkIntervalHours,
                ),
              ),
            ),
            _QuietToggleRow(
              title: 'Auto-check weekly',
              value: _retention.autoCheck,
              onChanged: (value) => setState(
                () => _retention = RetentionPolicy(
                  keepHourly: _retention.keepHourly,
                  keepDaily: _retention.keepDaily,
                  keepWeekly: _retention.keepWeekly,
                  keepMonthly: _retention.keepMonthly,
                  keepYearly: _retention.keepYearly,
                  autoPrune: _retention.autoPrune,
                  autoCheck: value,
                  checkIntervalHours: _retention.checkIntervalHours,
                ),
              ),
            ),
          ],
          const SizedBox(height: 32),
          const QuietSectionLabel('Constraints'),
          _QuietToggleRow(
            title: 'Wi-Fi only',
            value: _wifiOnly,
            onChanged: (value) => setState(() => _wifiOnly = value),
          ),
          _QuietToggleRow(
            title: 'Skip on low battery',
            value: _batteryAware,
            onChanged: (value) => setState(() => _batteryAware = value),
          ),
          _QuietToggleRow(
            title: 'Only when charging',
            value: _chargingOnly,
            onChanged: (value) => setState(() => _chargingOnly = value),
          ),
          const SizedBox(height: 40),
          QuietPrimaryButton(label: 'Save', busy: _saving, onPressed: _save),
          const SizedBox(height: 10),
          Row(
            children: [
              QuietLink(
                label: _syncing ? 'Syncing…' : 'Sync now',
                onTap: _saving || _syncing ? null : _syncNow,
              ),
              if (_syncing) ...[
                const SizedBox(width: 12),
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: 'Starting sync',
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _buildLoadError(BuildContext context) {
    final message = uiErrorMessage(
      _loadError!,
      fallback: 'Sync settings could not be loaded. Check your connection and try again.',
    );

    return AccessibleStatus(
      message: 'Could not load sync settings. $message',
      child: QuietEmptyState(
        title: 'Could not load sync settings',
        body: message,
        action: QuietLink(label: 'Retry', onTap: _retryLoad),
      ),
    );
  }

  List<Widget> _choiceRows<T>({
    required T value,
    required List<(String, T, String)> options,
    required ValueChanged<T> onChanged,
  }) {
    return [
      for (final option in options)
        _QuietChoiceRow(
          label: option.$1,
          description: option.$3,
          selected: option.$2 == value,
          onTap: () => onChanged(option.$2),
        ),
    ];
  }

  Widget _numberField(TextEditingController controller, String label) {
    return _labelledField(
      controller,
      label,
      keyboardType: TextInputType.number,
    );
  }

  Widget _labelledField(
    TextEditingController controller,
    String label, {
    String? hint,
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QuietFieldLabel(label),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          style: context.quietBody.copyWith(
            fontSize: 14,
            color: context.quietInk,
          ),
          decoration: InputDecoration(hintText: hint),
        ),
      ],
    );
  }
}

class _QuietChoiceRow extends StatelessWidget {
  const _QuietChoiceRow({
    required this.label,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.quietHair)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: context.quietTitle),
                    const SizedBox(height: 3),
                    Text(description, style: context.quietBodySm),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 12),
                QuietIcon('check', size: 16, color: context.quietInk),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _QuietToggleRow extends StatelessWidget {
  const _QuietToggleRow({
    required this.title,
    this.description,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = description == null ? title : '$title. $description';
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label,
      toggled: value,
      onTap: () => onChanged(!value),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.quietHair)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: context.quietTitle),
                  if (description != null) ...[
                    const SizedBox(height: 4),
                    Text(description!, style: context.quietBodySm),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _SaveErrorBanner extends StatelessWidget {
  const _SaveErrorBanner({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return AccessibleStatus(
      message: 'Could not save sync settings. $message',
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: context.quietHair),
            bottom: BorderSide(color: context.quietHair),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                message,
                style: context.quietBodySm.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(width: 12),
              QuietLink(label: 'Try again', onTap: onRetry),
            ],
          ],
        ),
      ),
    );
  }
}
