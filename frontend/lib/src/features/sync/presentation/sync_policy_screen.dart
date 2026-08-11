import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/sync_types.dart';
import '../data/sync_policy_service.dart';
import '../application/sync_job_queue.dart';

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
  bool _saving = false;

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
    final policy = await ref.read(syncPolicyServiceProvider).getPolicy(widget.repositoryId);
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
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final policy = SyncPolicy(
        mode: _mode,
        direction: _direction,
        trigger: _trigger,
        cronExpression: _cronController.text.trim().isEmpty ? null : _cronController.text.trim(),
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
      await ref.read(syncPolicyServiceProvider).savePolicy(widget.repositoryId, policy);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sync policy saved')),
        );
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync Policy'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Save'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _sectionTitle(context, 'Sync Mode'),
          _segmentedButton<SyncMode>(
            value: _mode,
            options: const [
              ('Backup', SyncMode.backup, 'Versioned snapshots'),
              ('One-Way', SyncMode.oneWay, 'Mirror files'),
              ('Two-Way', SyncMode.twoWay, 'Bidirectional'),
            ],
            onChanged: (v) => setState(() => _mode = v),
          ),
          const SizedBox(height: 16),
          _sectionTitle(context, 'Direction'),
          if (_mode == SyncMode.twoWay)
            _segmentedButton<SyncDirection>(
              value: _direction,
              options: const [
                ('Local→Remote', SyncDirection.localToRemote, 'Push changes'),
                ('Remote→Local', SyncDirection.remoteToLocal, 'Pull changes'),
                ('Both', SyncDirection.bidirectional, 'Sync both ways'),
              ],
              onChanged: (v) => setState(() => _direction = v),
            )
          else
            _segmentedButton<SyncDirection>(
              value: _direction,
              options: const [
                ('Local→Remote', SyncDirection.localToRemote, 'Push to remote'),
                ('Remote→Local', SyncDirection.remoteToLocal, 'Pull from remote'),
              ],
              onChanged: (v) => setState(() => _direction = v),
            ),
          const SizedBox(height: 16),
          _sectionTitle(context, 'Trigger'),
          _segmentedButton<SyncTrigger>(
            value: _trigger,
            options: const [
              ('Manual', SyncTrigger.manual, 'Sync when you tap'),
              ('Scheduled', SyncTrigger.scheduled, 'Run on a schedule'),
              ('File Change', SyncTrigger.onFileChange, 'When files change'),
              ('App Open', SyncTrigger.onAppOpen, 'When app opens'),
            ],
            onChanged: (v) => setState(() => _trigger = v),
          ),
          if (_trigger == SyncTrigger.scheduled) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _cronController,
              decoration: const InputDecoration(
                labelText: 'Cron expression',
                hintText: '0 */4 * * * (every 4 hours)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          if (_trigger == SyncTrigger.onFileChange) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _debounceController,
              decoration: const InputDecoration(
                labelText: 'Debounce (seconds)',
                hintText: '60',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
            ),
          ],
          if (_mode == SyncMode.oneWay) ...[
            const SizedBox(height: 16),
            SwitchListTile(
              title: const Text('Delete at destination (mirror mode)'),
              subtitle: const Text('When off, deleted source files are kept at destination'),
              value: _deleteAtDest,
              onChanged: (v) => setState(() => _deleteAtDest = v),
            ),
          ],
          if (_mode == SyncMode.twoWay) ...[
            const SizedBox(height: 16),
            _sectionTitle(context, 'Conflict Resolution'),
            _segmentedButton<ConflictResolution>(
              value: _conflictResolution,
              options: const [
                ('Newer', ConflictResolution.newer, 'Keep newer file'),
                ('Local', ConflictResolution.local, 'Local wins'),
                ('Remote', ConflictResolution.remote, 'Remote wins'),
                ('Ask', ConflictResolution.manual, 'Ask each time'),
              ],
              onChanged: (v) => setState(() => _conflictResolution = v),
            ),
          ],
          if (_mode == SyncMode.backup) ...[
            const SizedBox(height: 16),
            _sectionTitle(context, 'Retention Policy'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _numberField(_keepHourlyController, 'Hourly')),
                const SizedBox(width: 8),
                Expanded(child: _numberField(_keepDailyController, 'Daily')),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _numberField(_keepWeeklyController, 'Weekly')),
                const SizedBox(width: 8),
                Expanded(child: _numberField(_keepMonthlyController, 'Monthly')),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _numberField(_keepYearlyController, 'Yearly')),
                const SizedBox(width: 8),
                const Expanded(child: SizedBox()),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              title: const Text('Auto-prune after backup'),
              value: _retention.autoPrune,
              onChanged: (v) => setState(() => _retention = RetentionPolicy(
                keepHourly: _retention.keepHourly,
                keepDaily: _retention.keepDaily,
                keepWeekly: _retention.keepWeekly,
                keepMonthly: _retention.keepMonthly,
                keepYearly: _retention.keepYearly,
                autoPrune: v,
                autoCheck: _retention.autoCheck,
              )),
            ),
            SwitchListTile(
              title: const Text('Auto-check weekly'),
              value: _retention.autoCheck,
              onChanged: (v) => setState(() => _retention = RetentionPolicy(
                keepHourly: _retention.keepHourly,
                keepDaily: _retention.keepDaily,
                keepWeekly: _retention.keepWeekly,
                keepMonthly: _retention.keepMonthly,
                keepYearly: _retention.keepYearly,
                autoPrune: _retention.autoPrune,
                autoCheck: v,
              )),
            ),
          ],
          const SizedBox(height: 16),
          _sectionTitle(context, 'Constraints'),
          SwitchListTile(
            title: const Text('WiFi only'),
            value: _wifiOnly,
            onChanged: (v) => setState(() => _wifiOnly = v),
          ),
          SwitchListTile(
            title: const Text('Skip on low battery'),
            value: _batteryAware,
            onChanged: (v) => setState(() => _batteryAware = v),
          ),
          SwitchListTile(
            title: const Text('Only when charging'),
            value: _chargingOnly,
            onChanged: (v) => setState(() => _chargingOnly = v),
          ),
          const SizedBox(height: 40),
          ElevatedButton.icon(
            onPressed: _saving ? null : () => ref.read(syncJobQueueProvider).triggerManualJob(
              repositoryId: widget.repositoryId,
              mode: _mode,
            ),
            icon: const Icon(Icons.sync),
            label: const Text('Sync Now'),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
    );
  }

  Widget _numberField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      keyboardType: TextInputType.number,
    );
  }

  Widget _segmentedButton<T>({
    required T value,
    required List<(String label, T value, String subtitle)> options,
    required ValueChanged<T> onChanged,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((opt) {
        final selected = value == opt.$2;
        return ChoiceChip(
          label: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(opt.$1, style: TextStyle(fontWeight: selected ? FontWeight.bold : FontWeight.normal)),
              Text(opt.$3, style: TextStyle(fontSize: 11, color: selected ? null : colorScheme.onSurfaceVariant)),
            ],
          ),
          selected: selected,
          onSelected: (_) => onChanged(opt.$2),
        );
      }).toList(),
    );
  }
}
