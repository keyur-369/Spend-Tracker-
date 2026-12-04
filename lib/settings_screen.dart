import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_lock_service.dart';
import 'firebase_sync.dart';
import 'home_guide.dart';
import 'lock_screen.dart';
import 'messages.dart';
import 'month_report.dart';
import 'widget_sync.dart';

/// Unified Settings screen for App Lock, Privacy, and future app options.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.selectedMonth,
    this.guided = false,
  });

  final DateTime selectedMonth;
  final bool guided;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;
  bool _syncing = false;
  final _guideAnchors = {
    for (final target in HomeGuideTarget.values) target: GlobalKey(),
  };

  @override
  void initState() {
    super.initState();
    if (widget.guided) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _startSettingsGuide());
    }
  }

  Future<void> _startSettingsGuide() async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final outcome = await showSettingsGuide(context, anchors: _guideAnchors);
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, outcome);
    }
  }

  static const _timeoutOptions = <int, String>{
    0: 'Immediately',
    30: '30 seconds',
    60: '1 minute',
    300: '5 minutes',
  };

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _toggleAppLock(bool enable) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (enable) {
        final available = await AppLockService.isDeviceAuthAvailable();
        if (!available) {
          _showSnack(AppMessages.lockNotEnrolled);
          return;
        }
        final auth = await AppLockService.authenticateWithDevice(
          reason: AppMessages.lockConfirmReason,
        );
        if (!auth.success) {
          if (auth.errorMessage != null) {
            _showSnack(auth.errorMessage!);
          }
          return;
        }
        if (!mounted) return;
        final pinSet = await Navigator.push<bool>(
          context,
          MaterialPageRoute(builder: (_) => const PinSetupScreen()),
        );
        if (pinSet == true) {
          await AppLockService.setEnabled(true);
          _showSnack(AppMessages.lockEnabled);
        }
      } else {
        final confirmed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const _DisableAppLockDialog(),
        );
        if (confirmed != true || !mounted) return;
        await AppLockService.setEnabled(false);
        _showSnack(AppMessages.lockDisabled);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePin() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final auth = await AppLockService.authenticateWithDevice(
        reason: AppMessages.lockConfirmReason,
      );
      if (!auth.success) {
        if (auth.errorMessage != null) {
          _showSnack(auth.errorMessage!);
        }
        return;
      }
      if (!mounted) return;
      final updated = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => const PinSetupScreen(isChanging: true),
        ),
      );
      if (updated == true) {
        _showSnack(AppMessages.lockPinUpdated);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTimeout() async {
    final current = AppLockService.timeoutSeconds;
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                'Auto-lock after',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            for (final entry in _timeoutOptions.entries)
              ListTile(
                title: Text(entry.value),
                trailing: entry.key == current
                    ? Icon(
                        Icons.check_rounded,
                        color: Theme.of(ctx).colorScheme.primary,
                      )
                    : null,
                onTap: () => Navigator.pop(ctx, entry.key),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected != null) {
      await AppLockService.setTimeoutSeconds(selected);
      if (mounted) setState(() {});
    }
  }

  Future<void> _toggleScreenshots(bool allow) async {
    await AppLockService.setAllowScreenshots(allow);
    if (mounted) setState(() {});
  }

  Future<void> _toggleHideWidgetAmounts(bool hide) async {
    await AppLockService.setHideWidgetAmounts(hide);
    await updateHomeWidget();
    if (mounted) setState(() {});
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    final res = await CloudSync.syncAll();
    if (!mounted) return;
    setState(() => _syncing = false);
    if (res.ok) {
      _showSnack(AppMessages.syncSuccess);
    } else if (res.isOffline) {
      _showSnack(AppMessages.syncOffline);
    } else {
      _showSnack(AppMessages.syncFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lockEnabled = AppLockService.isEnabled;
    final timeoutLabel =
        _timeoutOptions[AppLockService.timeoutSeconds] ?? 'Immediately';

    final rows = <Widget>[
      _SectionHeader(title: 'Security & privacy', color: cs.primary),
      SwitchListTile(
        key: _guideAnchors[HomeGuideTarget.appLock],
        secondary: const Icon(Icons.lock_outline_rounded),
        title: const Text('App lock'),
        subtitle: const Text(
          'Require biometrics, device PIN, or app PIN to open',
        ),
        value: lockEnabled,
        onChanged: _busy || widget.guided ? null : _toggleAppLock,
      ),
      if (lockEnabled || widget.guided) ...[
        ListTile(
          key: _guideAnchors[HomeGuideTarget.autoLock],
          leading: const Icon(Icons.timer_outlined),
          title: const Text('Auto-lock after'),
          subtitle: Text(timeoutLabel),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: widget.guided ? null : _pickTimeout,
        ),
        ListTile(
          key: _guideAnchors[HomeGuideTarget.changePin],
          leading: const Icon(Icons.pin_outlined),
          title: const Text('Change PIN'),
          subtitle: const Text('Update your 4-digit fallback PIN'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _busy || widget.guided ? null : _changePin,
        ),
        SwitchListTile(
          key: _guideAnchors[HomeGuideTarget.screenshots],
          secondary: const Icon(Icons.screenshot_outlined),
          title: const Text('Allow screenshots'),
          subtitle: const Text(
            'Off hides app preview in recent apps and blocks screenshots',
          ),
          value: AppLockService.allowScreenshots,
          onChanged: widget.guided ? null : _toggleScreenshots,
        ),
      ],
      SwitchListTile(
        key: _guideAnchors[HomeGuideTarget.widgetAmounts],
        secondary: const Icon(Icons.widgets_outlined),
        title: const Text('Hide amounts on widgets'),
        subtitle: const Text('Show ₹ •••• instead of totals on home widgets'),
        value: AppLockService.hideWidgetAmounts,
        onChanged: widget.guided ? null : _toggleHideWidgetAmounts,
      ),
      const Divider(height: 1),
      _SectionHeader(title: 'Data & reports', color: cs.primary),
      ListTile(
        key: _guideAnchors[HomeGuideTarget.cloudSync],
        leading: _syncing
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.sync_rounded),
        title: const Text('Cloud sync'),
        subtitle: Text(_syncing ? 'Syncing...' : CloudSync.statusText),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _syncing || widget.guided ? null : _syncNow,
      ),
      ListTile(
        key: _guideAnchors[HomeGuideTarget.monthReport],
        leading: const Icon(Icons.summarize_outlined),
        title: const Text('Month report'),
        subtitle: const Text('View, share, save, or print monthly PDF'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: widget.guided
            ? null
            : () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        MonthReportScreen(month: widget.selectedMonth),
                  ),
                );
              },
      ),
      const Divider(height: 1),
      _SectionHeader(title: 'Help', color: cs.primary),
      ListTile(
        key: _guideAnchors[HomeGuideTarget.replay],
        leading: const Icon(Icons.help_outline_rounded),
        title: const Text('How to use Spend Tracker'),
        subtitle: const Text('Replay the dashboard and Settings tour'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: widget.guided ? null : () => Navigator.pop(context, true),
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: widget.guided
          ? SingleChildScrollView(child: Column(children: rows))
          : ListView(children: rows),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _DisableAppLockDialog extends StatefulWidget {
  const _DisableAppLockDialog();

  @override
  State<_DisableAppLockDialog> createState() => _DisableAppLockDialogState();
}

class _DisableAppLockDialogState extends State<_DisableAppLockDialog> {
  final _pin = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _confirm({bool useDevice = false}) async {
    if (_busy) return;
    if (!useDevice && _pin.text.length != 4) {
      setState(() => _error = 'Enter your 4-digit app PIN.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (useDevice) {
        final auth = await AppLockService.authenticateWithDevice(
          reason: AppMessages.lockConfirmReason,
        );
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        if (auth.success) {
          Navigator.pop(context, true);
        } else {
          setState(() => _error = auth.errorMessage);
        }
        return;
      }

      final result = await AppLockService.verifySettingsPin(_pin.text);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (result.verified) {
        Navigator.pop(context, true);
      } else {
        _pin.clear();
        setState(() {
          _error = result.waitSeconds > 0
              ? AppMessages.lockCountdown(result.waitSeconds)
              : AppMessages.lockWrongPin;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Couldn’t verify your PIN. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('Turn off App Lock?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Confirm with your current app PIN or device lock.'),
            const SizedBox(height: 12),
            TextField(
              controller: _pin,
              enabled: !_busy,
              obscureText: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              onSubmitted: (_) => _confirm(),
              decoration: InputDecoration(
                labelText: 'App PIN',
                errorText: _error,
                errorMaxLines: 3,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _confirm(useDevice: true),
            child: const Text('Use device lock'),
          ),
          FilledButton(
            onPressed: _busy ? null : () => _confirm(),
            child: const Text('Turn off'),
          ),
        ],
      );
}
