import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'app_lock_service.dart';
import 'app_theme.dart';
import 'appearance_screen.dart';
import 'firebase_session.dart';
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
    this.onReplay,
    this.actions = const [],
  });

  final DateTime selectedMonth;
  final bool guided;
  final VoidCallback? onReplay;
  final List<(IconData, String, VoidCallback)> actions;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;
  bool _linkingGoogle = false;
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

  Future<void> _linkGoogle() async {
    setState(() => _linkingGoogle = true);
    try {
      if (await FirebaseSession.linkGoogleToCurrentAccount()) {
        _showSnack('Google sign-in linked to this account.');
      }
    } catch (error) {
      _showSnack(AppMessages.authError(error));
    } finally {
      if (mounted) setState(() => _linkingGoogle = false);
    }
  }

  List<Widget> _actionRows(int start, int end) => [
        for (final (icon, title, action)
            in widget.actions.skip(start).take(end - start))
          ListTile(
              leading: _SettingsIcon(icon),
              title: Text(title),
              onTap: action,
              trailing: const Icon(Icons.chevron_right_rounded, size: 20)),
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lockEnabled = AppLockService.isEnabled;
    final timeoutLabel =
        _timeoutOptions[AppLockService.timeoutSeconds] ?? 'Immediately';
    final reportMonth = DateFormat.yMMMM().format(widget.selectedMonth);
    final appearance = AppearanceScope.maybeOf(context)?.value;
    final providers = FirebaseSession.currentUser?.providerData
        .map((info) => info.providerId);
    final canLinkGoogle = providers?.contains('password') == true &&
        providers?.contains('google.com') == false;

    final sections = [
      if (!widget.guided && canLinkGoogle) ...[
        _SettingsSection(
          title: 'Account',
          rows: [
            ListTile(
              leading: const _SettingsIcon(Icons.link_rounded),
              title: const Text('Link Google sign-in'),
              subtitle: Text(_linkingGoogle
                  ? 'Connecting to Google…'
                  : 'Use Google to sign in to this account'),
              onTap: _linkingGoogle ? null : _linkGoogle,
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
      if (!widget.guided && appearance != null) ...[
        _SettingsSection(
          title: 'Display',
          rows: [
            ListTile(
              leading: const _SettingsIcon(Icons.palette_outlined),
              title: const Text('Appearance'),
              subtitle: Text(
                  '${appearance.palette.label} · ${modeLabel(appearance.mode)}'),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AppearanceScreen()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
      _SettingsSection(
        title: 'Security & privacy',
        rows: [
          SwitchListTile(
            key: _guideAnchors[HomeGuideTarget.appLock],
            secondary: _SettingsIcon(
              lockEnabled
                  ? Icons.lock_outline_rounded
                  : Icons.lock_open_rounded,
              highlighted: true,
            ),
            title: const Text('App lock'),
            subtitle: const Text('Biometrics, device lock, or PIN'),
            value: lockEnabled,
            onChanged: _busy || widget.guided ? null : _toggleAppLock,
          ),
          if (lockEnabled || widget.guided) ...[
            ListTile(
              key: _guideAnchors[HomeGuideTarget.autoLock],
              leading: const _SettingsIcon(Icons.timer_outlined),
              title: const Text('Auto-lock after'),
              subtitle: Text(timeoutLabel),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: widget.guided ? null : _pickTimeout,
            ),
            ListTile(
              key: _guideAnchors[HomeGuideTarget.changePin],
              leading: const _SettingsIcon(Icons.pin_outlined),
              title: const Text('Change PIN'),
              subtitle: const Text('Update your 4-digit fallback PIN'),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: _busy || widget.guided ? null : _changePin,
            ),
            SwitchListTile(
              key: _guideAnchors[HomeGuideTarget.screenshots],
              secondary: const _SettingsIcon(Icons.screenshot_outlined),
              title: const Text('Allow screenshots'),
              subtitle: const Text('Also controls the recent apps preview'),
              value: AppLockService.allowScreenshots,
              onChanged: widget.guided ? null : _toggleScreenshots,
            ),
          ],
          SwitchListTile(
            key: _guideAnchors[HomeGuideTarget.widgetAmounts],
            secondary: const _SettingsIcon(Icons.widgets_outlined),
            title: const Text('Hide widget amounts'),
            subtitle: const Text('Mask home screen totals'),
            value: AppLockService.hideWidgetAmounts,
            onChanged: widget.guided ? null : _toggleHideWidgetAmounts,
          ),
        ],
      ),
      const SizedBox(height: 24),
      _SettingsSection(
        title: 'Data & reports',
        rows: [
          ListTile(
            key: _guideAnchors[HomeGuideTarget.monthReport],
            leading: const _SettingsIcon(Icons.receipt_long_outlined),
            title: const Text('Month report'),
            subtitle: Text('$reportMonth · PDF'),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: widget.guided
                ? null
                : () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            MonthReportScreen(month: widget.selectedMonth),
                      ),
                    ),
          ),
        ],
      ),
      const SizedBox(height: 24),
      if (widget.actions.isNotEmpty) ...[
        _SettingsSection(title: 'Profile & accounts', rows: _actionRows(0, 3)),
        const SizedBox(height: 24),
        _SettingsSection(
            title: 'Backup, import & preferences', rows: _actionRows(3, 7)),
        const SizedBox(height: 24),
      ],
      _SettingsSection(
        title: 'Help',
        rows: [
          ListTile(
            key: _guideAnchors[HomeGuideTarget.replay],
            leading: const _SettingsIcon(Icons.help_outline_rounded),
            title: const Text('How to use Spend Tracker'),
            subtitle: const Text('Replay the guided tour'),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: widget.guided
                ? null
                : widget.onReplay ?? () => Navigator.pop(context, true),
          ),
          ..._actionRows(7, 9),
        ],
      ),
    ];

    return Scaffold(
      backgroundColor: widget.actions.isEmpty ? null : Colors.transparent,
      appBar: CurvedGradientAppBar(
        automaticallyImplyLeading: widget.actions.isEmpty,
        title: 'Settings',
        icon: Icons.settings_outlined,
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListTileTheme(
                data: ListTileThemeData(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  minLeadingWidth: 36,
                  horizontalTitleGap: 12,
                  minVerticalPadding: 12,
                  iconColor: colors.onSurfaceVariant,
                  titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                  subtitleTextStyle: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: sections,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        Material(
          color: colors.surfaceContainerLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var index = 0; index < rows.length; index++) ...[
                if (index > 0)
                  Padding(
                    padding:
                        const EdgeInsetsDirectional.only(start: 64, end: 16),
                    child: Divider(
                      height: 1,
                      color: colors.outlineVariant.withValues(alpha: 0.65),
                    ),
                  ),
                rows[index],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsIcon extends StatelessWidget {
  const _SettingsIcon(this.icon, {this.highlighted = false});

  final IconData icon;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: highlighted ? colors.primaryContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        icon,
        size: 20,
        color:
            highlighted ? colors.onPrimaryContainer : colors.onSurfaceVariant,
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
