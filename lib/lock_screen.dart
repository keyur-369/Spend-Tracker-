import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_lock_service.dart';
import 'firebase_session.dart';
import 'login_screen.dart';
import 'messages.dart';

/// Root-level lock overlay shown when App Lock is engaged.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key, this.navigatorKey});

  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen>
    with SingleTickerProviderStateMixin {
  String _pin = '';
  String? _errorText;
  bool _verifying = false;
  bool _biometricBusy = false;

  int _wrongAttempts = 0;
  int _lockoutCount = 0;
  int _cooldownSeconds = 0;
  Timer? _cooldownTimer;

  late final AnimationController _shakeController;
  final _lockNavKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tryBiometrics();
    });
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _shakeController.dispose();
    super.dispose();
  }

  Future<void> _tryBiometrics() async {
    if (_biometricBusy || !mounted) return;
    final available = await AppLockService.isDeviceAuthAvailable();
    if (!available || !mounted) return;

    setState(() {
      _biometricBusy = true;
      _errorText = null;
    });

    final result = await AppLockService.authenticateWithDevice(
      reason: AppMessages.lockBiometricReason,
    );
    if (!mounted) return;

    setState(() => _biometricBusy = false);

    if (result.success) {
      AppLockService.unlock();
      return;
    }

    if (result.errorMessage != null) {
      setState(() => _errorText = result.errorMessage);
    }
  }

  void _onDigit(String digit) {
    if (_verifying || _cooldownSeconds > 0 || _pin.length >= 4) return;
    HapticFeedback.lightImpact();
    setState(() {
      _errorText = null;
      _pin += digit;
    });
    if (_pin.length == 4) {
      _verifyEnteredPin();
    }
  }

  void _onBackspace() {
    if (_verifying || _cooldownSeconds > 0 || _pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _errorText = null;
    });
  }

  Future<void> _verifyEnteredPin() async {
    setState(() => _verifying = true);
    final ok = await AppLockService.verifyPin(_pin);
    if (!mounted) return;

    if (ok) {
      HapticFeedback.mediumImpact();
      setState(() {
        _verifying = false;
        _pin = '';
        _wrongAttempts = 0;
        _lockoutCount = 0;
      });
      AppLockService.unlock();
      return;
    }

    HapticFeedback.heavyImpact();
    _shakeController.forward(from: 0);
    _wrongAttempts += 1;

    if (_wrongAttempts >= 5) {
      final duration = 30 * (1 << _lockoutCount);
      _lockoutCount += 1;
      _wrongAttempts = 0;
      _startCooldown(duration);
      setState(() {
        _verifying = false;
        _pin = '';
        _errorText = AppMessages.lockCountdown(_cooldownSeconds);
      });
    } else {
      setState(() {
        _verifying = false;
        _pin = '';
        _errorText = AppMessages.lockWrongPin;
      });
    }
  }

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() {
          _cooldownSeconds = 0;
          _errorText = null;
        });
      } else {
        setState(() {
          _cooldownSeconds -= 1;
          _errorText = AppMessages.lockCountdown(_cooldownSeconds);
        });
      }
    });
  }

  Future<void> _confirmForgotPin() async {
    final dialogCtx = _lockNavKey.currentContext ?? context;
    final colors = Theme.of(dialogCtx).colorScheme;
    final confirmed = await showDialog<bool>(
      context: dialogCtx,
      builder: (ctx) => AlertDialog(
        title: const Text(AppMessages.lockForgotTitle),
        content: const Text(AppMessages.lockForgotBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            ),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await FirebaseSession.signOut();
    AppLockService.unlock();

    final nav = widget.navigatorKey?.currentState;
    if (nav != null) {
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: _lockNavKey,
      onGenerateRoute: (_) => MaterialPageRoute(
        builder: (navCtx) => _buildLockBody(navCtx),
      ),
    );
  }

  Widget _buildLockBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final statusText = _cooldownSeconds > 0
        ? AppMessages.lockCountdown(_cooldownSeconds)
        : (_errorText ?? AppMessages.lockSubtitle);

    return PopScope(
      canPop: false,
      child: Material(
        color: cs.surface,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              children: [
                const SizedBox(height: 24),
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.lock_rounded,
                    size: 30,
                    color: cs.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  AppMessages.lockTitle,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  statusText,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: (_errorText != null || _cooldownSeconds > 0)
                        ? cs.error
                        : cs.onSurfaceVariant,
                    fontWeight: (_errorText != null || _cooldownSeconds > 0)
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
                const SizedBox(height: 28),
                AnimatedBuilder(
                  animation: _shakeController,
                  builder: (context, child) {
                    final dx = math.sin(_shakeController.value * math.pi * 6) *
                        10 *
                        (1 - _shakeController.value);
                    return Transform.translate(
                      offset: Offset(dx, 0),
                      child: child,
                    );
                  },
                  child: _PinDots(length: _pin.length, hasError: _errorText != null),
                ),
                const Spacer(),
                _PinKeypad(
                  disabled: _verifying || _cooldownSeconds > 0,
                  onDigit: _onDigit,
                  onBackspace: _onBackspace,
                  leftAction: IconButton(
                    onPressed: _biometricBusy ? null : _tryBiometrics,
                    icon: const Icon(Icons.fingerprint_rounded, size: 30),
                    style: IconButton.styleFrom(
                      fixedSize: const Size(72, 72),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: _biometricBusy ? null : _tryBiometrics,
                      icon: const Icon(Icons.fingerprint_rounded, size: 18),
                      label: const Text(AppMessages.lockUseBiometrics),
                    ),
                    TextButton(
                      onPressed: _confirmForgotPin,
                      child: const Text(AppMessages.lockForgotPin),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen 4-digit PIN setup / confirmation flow (entered twice).
class PinSetupScreen extends StatefulWidget {
  const PinSetupScreen({super.key, this.isChanging = false});

  final bool isChanging;

  @override
  State<PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends State<PinSetupScreen>
    with SingleTickerProviderStateMixin {
  String _firstPin = '';
  String _pin = '';
  bool _confirming = false;
  String? _errorText;
  late final AnimationController _shakeController;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
  }

  @override
  void dispose() {
    _shakeController.dispose();
    super.dispose();
  }

  void _onDigit(String digit) {
    if (_pin.length >= 4) return;
    HapticFeedback.lightImpact();
    setState(() {
      _errorText = null;
      _pin += digit;
    });
    if (_pin.length == 4) {
      _handleComplete();
    }
  }

  void _onBackspace() {
    if (_pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _errorText = null;
    });
  }

  Future<void> _handleComplete() async {
    if (!_confirming) {
      setState(() {
        _firstPin = _pin;
        _pin = '';
        _confirming = true;
      });
      return;
    }

    if (_pin != _firstPin) {
      HapticFeedback.heavyImpact();
      _shakeController.forward(from: 0);
      setState(() {
        _firstPin = '';
        _pin = '';
        _confirming = false;
        _errorText = AppMessages.lockPinMismatch;
      });
      return;
    }

    HapticFeedback.mediumImpact();
    await AppLockService.savePin(_pin);
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = _confirming
        ? AppMessages.lockPinConfirmTitle
        : AppMessages.lockPinCreateTitle;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isChanging ? 'Change PIN' : 'Set App PIN'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            children: [
              const SizedBox(height: 24),
              Icon(Icons.pin_outlined, size: 40, color: cs.primary),
              const SizedBox(height: 16),
              Text(
                title,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _errorText ?? 'Use a 4-digit PIN as a fallback when needed.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: _errorText != null ? cs.error : cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 28),
              AnimatedBuilder(
                animation: _shakeController,
                builder: (context, child) {
                  final dx = math.sin(_shakeController.value * math.pi * 6) *
                      10 *
                      (1 - _shakeController.value);
                  return Transform.translate(
                    offset: Offset(dx, 0),
                    child: child,
                  );
                },
                child: _PinDots(length: _pin.length, hasError: _errorText != null),
              ),
              const Spacer(),
              _PinKeypad(
                disabled: false,
                onDigit: _onDigit,
                onBackspace: _onBackspace,
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _PinDots extends StatelessWidget {
  const _PinDots({required this.length, this.hasError = false});

  final int length;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final activeColor = hasError ? cs.error : cs.primary;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(4, (i) {
        final filled = i < length;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          margin: const EdgeInsets.symmetric(horizontal: 10),
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: filled ? activeColor : Colors.transparent,
            border: Border.all(
              color: filled ? activeColor : cs.outline,
              width: 2,
            ),
          ),
        );
      }),
    );
  }
}

class _PinKeypad extends StatelessWidget {
  const _PinKeypad({
    required this.disabled,
    required this.onDigit,
    required this.onBackspace,
    this.leftAction,
  });

  final bool disabled;
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final Widget? leftAction;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildRow(['1', '2', '3']),
        const SizedBox(height: 12),
        _buildRow(['4', '5', '6']),
        const SizedBox(height: 12),
        _buildRow(['7', '8', '9']),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            SizedBox(
              width: 72,
              height: 72,
              child: leftAction ?? const SizedBox.shrink(),
            ),
            _DigitButton(
              digit: '0',
              disabled: disabled,
              onTap: () => onDigit('0'),
            ),
            SizedBox(
              width: 72,
              height: 72,
              child: IconButton(
                onPressed: disabled ? null : onBackspace,
                icon: const Icon(Icons.backspace_outlined, size: 24),
                style: IconButton.styleFrom(fixedSize: const Size(72, 72)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRow(List<String> digits) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: digits
          .map(
            (d) => _DigitButton(
              digit: d,
              disabled: disabled,
              onTap: () => onDigit(d),
            ),
          )
          .toList(),
    );
  }
}

class _DigitButton extends StatelessWidget {
  const _DigitButton({
    required this.digit,
    required this.disabled,
    required this.onTap,
  });

  final String digit;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: disabled ? null : onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 72,
          height: 72,
          child: Center(
            child: Text(
              digit,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
