import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/platform_detection.dart';
import '../../backup/data/backup_settings_writer.dart';
import '../../backup/domain/backup_plan.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../permissions/application/notification_permission_controller.dart';
import '../application/sync_job_queue.dart';
import '../data/device_conditions.dart';
import '../data/sync_policy_service.dart';
import '../domain/sync_types.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';

class SyncPolicyScreen extends ConsumerStatefulWidget {
  final String repositoryId;

  const SyncPolicyScreen({super.key, required this.repositoryId});

  @override
  ConsumerState<SyncPolicyScreen> createState() => _SyncPolicyScreenState();
}

class _SyncPolicyScreenState extends ConsumerState<SyncPolicyScreen> {
  late SyncPolicy _policy;
  late SyncTrigger _trigger;
  late BackupFrequency _frequency;
  late RetentionPolicy _retention;
  late NetworkConstraint _network;
  late bool _batteryAware;
  late bool _chargingOnly;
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
  String? _conditionsKey;
  Future<String?>? _conditionsFuture;

  @override
  void initState() {
    super.initState();
    _loadPolicy();
  }

  @override
  void dispose() {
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
        _policy = policy;
        _trigger = policy.trigger;
        _frequency = BackupFrequency.ofCron(policy.cronExpression);
        _retention = policy.retention;
        _network = policy.network;
        _batteryAware = policy.batteryAware;
        _chargingOnly = policy.chargingOnly;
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
      // Only what this page shows is changed: the folders and the other
      // settings of the backup stay as they were loaded.
      final policy = _policy.copyWith(
        trigger: _trigger,
        cronExpression: _trigger == SyncTrigger.scheduled
            ? _frequency.cron
            : null,
        debounceSeconds: _keepValue(
          _debounceController,
          _policy.debounceSeconds,
        ),
        retention: RetentionPolicy(
          keepHourly: _keepValue(_keepHourlyController, _retention.keepHourly),
          keepDaily: _keepValue(_keepDailyController, _retention.keepDaily),
          keepWeekly: _keepValue(_keepWeeklyController, _retention.keepWeekly),
          keepMonthly: _keepValue(
            _keepMonthlyController,
            _retention.keepMonthly,
          ),
          keepYearly: _keepValue(_keepYearlyController, _retention.keepYearly),
          autoCleanup: _retention.autoCleanup,
          autoCheck: _retention.autoCheck,
          checkIntervalHours: _retention.checkIntervalHours,
        ),
        network: _network,
        batteryAware: _batteryAware,
        chargingOnly: _chargingOnly,
      );
      await ref
          .read(syncPolicyServiceProvider)
          .savePolicy(widget.repositoryId, policy);
      await ref
          .read(backupSettingsWriterProvider)
          .writeSaved(widget.repositoryId);
      if (!kIsWeb) {
        try {
          ref.read(schedulerTransportProvider).wake();
        } on Object catch (error) {
          debugPrint('[SyncPolicyScreen] scheduler wake failed: $error');
        }
      }
      if (!mounted) return;
      if (policy.trigger != SyncTrigger.manual) {
        unawaited(
          ref
              .read(notificationPermissionControllerProvider.notifier)
              .requestPermission(onlyOnce: true),
        );
      }
      showToneToast(
        context,
        message: 'Sync rules saved',
        type: ToneToastType.success,
      );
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
      final job = await ref
          .read(syncJobQueueProvider)
          .triggerManualJob(repositoryId: widget.repositoryId);
      if (!mounted) return;
      showToneToast(
        context,
        message: job.status.manualRunMessage,
        type: ToneToastType.info,
      );
    } catch (error) {
      debugPrint('[SyncPolicyScreen] sync now failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: "The backup didn't finish. Check the backup plan.",
        ),
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  int _keepValue(TextEditingController controller, int fallback) {
    final value = int.tryParse(controller.text.trim());
    return value == null || value < 0 ? fallback : value;
  }

  /// Asks the same device-condition service the automatic runs use whether
  /// the current rules hold a run back.
  void _syncConstraintConditions() {
    final key = '$_network|$_batteryAware|$_chargingOnly';
    if (key == _conditionsKey) return;
    _conditionsKey = key;
    _conditionsFuture = ref
        .read(deviceConditionsProvider)
        .blockedReason(
          batteryAware: _batteryAware,
          chargingOnly: _chargingOnly,
          network: _network,
        );
  }

  Future<bool> _confirmCleanup() {
    final hourly = _keepValue(_keepHourlyController, _retention.keepHourly);
    final daily = _keepValue(_keepDailyController, _retention.keepDaily);
    final weekly = _keepValue(_keepWeeklyController, _retention.keepWeekly);
    final monthly = _keepValue(_keepMonthlyController, _retention.keepMonthly);
    final yearly = _keepValue(_keepYearlyController, _retention.keepYearly);
    return showReviewSheet(
      context,
      title: 'Clean up old versions?',
      subtitle:
          'Versions outside these keep counts will be deleted at the next '
          'weekly cleanup. Deleted versions can\'t be restored.',
      rows: [
        ToneReviewRow('Hourly', '$hourly'),
        ToneReviewRow('Daily', '$daily'),
        ToneReviewRow('Weekly', '$weekly'),
        ToneReviewRow('Monthly', '$monthly'),
        ToneReviewRow('Yearly', '$yearly'),
      ],
      commitLabel: 'Turn on',
      cancelLabel: 'Cancel',
      rowHeight: 40,
    );
  }

  Future<void> _setCleanup(bool value) async {
    if (value) {
      // Cleanup deletes versions for good: confirm before arming it.
      final confirmed = await _confirmCleanup();
      if (!mounted || confirmed != true) return;
    }
    setState(
      () => _retention = RetentionPolicy(
        keepHourly: _retention.keepHourly,
        keepDaily: _retention.keepDaily,
        keepWeekly: _retention.keepWeekly,
        keepMonthly: _retention.keepMonthly,
        keepYearly: _retention.keepYearly,
        autoCleanup: value,
        autoCheck: _retention.autoCheck,
        checkIntervalHours: _retention.checkIntervalHours,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || !_loaded) {
      return QuietPage(
        maxWidth: 1200,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TonePushedHeader(
              title: 'Sync rules',
              onBack: () => Navigator.of(context).maybePop(),
              wideEdgeOutset: 80,
            ),
            SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 56 : 49),
            if (_loadError != null)
              _buildLoadError(context)
            else
              AccessibleStatus(
                message: 'Loading sync settings',
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final skeleton = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const ToneSkeleton(rows: 5),
                        const SizedBox(height: 16),
                        Text(
                          'Loading sync settings',
                          style: context.toneBody.copyWith(fontSize: 13),
                        ),
                      ],
                    );
                    if (constraints.maxWidth < 820) return skeleton;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: skeleton),
                        const SizedBox(width: 40),
                        const SizedBox(
                          width: 400,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ToneSkeleton(rows: 4),
                              SizedBox(height: 16),
                              ToneSkeleton(rows: 3),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      );
    }

    _syncConstraintConditions();

    return QuietPage(
      maxWidth: 1200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'Sync rules',
            onBack: () => Navigator.of(context).maybePop(),
            wideEdgeOutset: 80,
          ),
          SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 56 : 25),
          if (_saveError != null) ...[
            AccessibleStatus(
              message:
                  'Could not save sync settings. '
                  '${uiErrorMessage(_saveError!, fallback: 'Your changes were not saved. Try again.')}',
              child: ToneBanner(
                role: ToneRole.rose,
                icon: 'circle-alert',
                title: uiErrorMessage(
                  _saveError!,
                  fallback: 'Your changes were not saved. Try again.',
                ),
                actionLabel: 'Try again',
                onAction: _saving ? null : _save,
              ),
            ),
            const SizedBox(height: 24),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 820;
              final note = Text(
                'To mirror or two-way sync a folder, add a folder sync pair.',
                style: context.toneBody,
              );
              final trigger = _buildTriggerSection();
              final retention = _buildRetentionSection(
                showMaintenanceCap: wide,
              );
              final constraintsSection = _buildConstraintsSection();
              final saveSection = _buildSaveSection(wide: wide);

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          note,
                          const SizedBox(height: 16),
                          trigger,
                          saveSection,
                        ],
                      ),
                    ),
                    const SizedBox(width: 40),
                    SizedBox(
                      width: 400,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          retention,
                          const SizedBox(height: 24),
                          constraintsSection,
                        ],
                      ),
                    ),
                  ],
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  note,
                  const SizedBox(height: 16),
                  trigger,
                  const SizedBox(height: 24),
                  retention,
                  const SizedBox(height: 24),
                  constraintsSection,
                  saveSection,
                ],
              );
            },
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _buildTriggerSection() {
    final phone = isPhonePlatform();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Trigger'),
        ToneGroupCard(
          children: [
            for (final (label, value, description) in [
              ('Manual', SyncTrigger.manual, 'Sync when you tap'),
              ('Scheduled', SyncTrigger.scheduled, 'Run on a schedule'),
              // A plan made on a computer can have it; a phone never offers it.
              if (!phone || _policy.trigger == SyncTrigger.onFileChange)
                (
                  'File change',
                  SyncTrigger.onFileChange,
                  phone
                      ? '$fileChangeNotOnPhone. Choose another one.'
                      : 'Run when files change',
                ),
              ('App open', SyncTrigger.onAppOpen, 'Run when the app opens'),
            ])
              ToneChoiceRow(
                title: label,
                description: description,
                selected: _trigger == value,
                onTap: () => setState(() => _trigger = value),
              ),
          ],
        ),
        if (_trigger == SyncTrigger.scheduled) ...[
          const SizedBox(height: 16),
          const ToneSectionLabel('How often'),
          ToneGroupCard(
            children: [
              for (final frequency in BackupFrequency.scheduled)
                ToneChoiceRow(
                  title: frequency.label,
                  selected: _frequency == frequency,
                  onTap: () => setState(() => _frequency = frequency),
                ),
            ],
          ),
        ],
        if (_trigger == SyncTrigger.onFileChange) ...[
          const SizedBox(height: 16),
          ToneField(
            label: 'Debounce (seconds)',
            controller: _debounceController,
            hint: '60',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
        ],
      ],
    );
  }

  Widget _buildRetentionSection({required bool showMaintenanceCap}) {
    Widget numberField(TextEditingController controller, String label) =>
        ToneField(
          label: label,
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Retention'),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: numberField(_keepHourlyController, 'Hourly')),
            const SizedBox(width: 16),
            Expanded(child: numberField(_keepDailyController, 'Daily')),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: numberField(_keepWeeklyController, 'Weekly')),
            const SizedBox(width: 16),
            Expanded(child: numberField(_keepMonthlyController, 'Monthly')),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: numberField(_keepYearlyController, 'Yearly')),
            const SizedBox(width: 16),
            const Expanded(child: SizedBox()),
          ],
        ),
        SizedBox(height: showMaintenanceCap ? 24 : 8),
        if (showMaintenanceCap) ...[const ToneSectionLabel('Maintenance')],
        ToneGroupCard(
          children: [
            ToneToggleRow(
              title: 'Clean up old versions weekly',
              value: _retention.autoCleanup,
              onChanged: _setCleanup,
            ),
            ToneToggleRow(
              title: 'Auto-check weekly',
              value: _retention.autoCheck,
              onChanged: (value) => setState(
                () => _retention = RetentionPolicy(
                  keepHourly: _retention.keepHourly,
                  keepDaily: _retention.keepDaily,
                  keepWeekly: _retention.keepWeekly,
                  keepMonthly: _retention.keepMonthly,
                  keepYearly: _retention.keepYearly,
                  autoCleanup: _retention.autoCleanup,
                  autoCheck: value,
                  checkIntervalHours: _retention.checkIntervalHours,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildConstraintsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Constraints'),
        ToneGroupCard(
          children: [
            ToneToggleRow(
              title: 'Wi-Fi only',
              value: _network == NetworkConstraint.wifiOnly,
              onChanged: (value) => setState(
                () => _network = value
                    ? NetworkConstraint.wifiOnly
                    : NetworkConstraint.any,
              ),
            ),
            ToneToggleRow(
              title: 'Skip on low battery',
              value: _batteryAware,
              onChanged: (value) => setState(() => _batteryAware = value),
            ),
            ToneToggleRow(
              title: 'Only when charging',
              value: _chargingOnly,
              onChanged: (value) => setState(() => _chargingOnly = value),
            ),
          ],
        ),
        _buildConstraintNotice(),
      ],
    );
  }

  Widget _buildConstraintNotice() {
    final future = _conditionsFuture;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<String?>(
      future: future,
      builder: (context, snapshot) {
        final reason = snapshot.data;
        if (reason == null) return const SizedBox.shrink();
        final wifi = reason.toLowerCase().contains('wi-fi');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 28),
            const Center(
              child: ToneIllustration(
                ToneIllustrationSubject.paused,
                size: 170,
              ),
            ),
            const SizedBox(height: 24),
            ToneBanner(
              role: ToneRole.amber,
              title: wifi ? 'Waiting for Wi-Fi' : 'Waiting for a charger',
              icon: wifi ? 'wifi' : 'battery-medium',
            ),
          ],
        );
      },
    );
  }

  Widget _buildSaveSection({required bool wide}) {
    final mono = context.mono;
    final saveButton = ToneButton(
      label: 'Save',
      loading: _saving,
      expand: true,
      onPressed: _saving ? null : _save,
    );
    final syncAction = ToneLink(
      color: context.mono.ink,
      label: _syncing ? 'Syncing…' : 'Sync now',
      onTap: _saving || _syncing ? null : _syncNow,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (wide)
            Row(
              children: [
                SizedBox(width: 240, child: saveButton),
                const SizedBox(width: 28),
                syncAction,
                if (_syncing) ...[
                  const SizedBox(width: 8),
                  Semantics(
                    label: 'Starting sync',
                    child: ToneLoader(size: 16, color: mono.muted),
                  ),
                ],
              ],
            )
          else ...[
            saveButton,
            const SizedBox(height: 16),
            Row(
              children: [
                syncAction,
                if (_syncing) ...[
                  const SizedBox(width: 8),
                  Semantics(
                    label: 'Starting sync',
                    child: ToneLoader(size: 16, color: mono.muted),
                  ),
                ],
              ],
            ),
          ],
          if (_syncing) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: wide ? 320 : 240,
              child: ToneProgressBar(
                indeterminate: true,
                role: ToneRole.violet,
              ),
            ),
          ],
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
      child: ToneEmptyState(
        subject: ToneIllustrationSubject.error,
        title: 'Could not load sync settings',
        body: message,
        actionLabel: 'Retry',
        onAction: _retryLoad,
      ),
    );
  }
}
