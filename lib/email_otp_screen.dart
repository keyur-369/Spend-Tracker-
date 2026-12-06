import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'email_otp_service.dart';
import 'firebase_session.dart';
import 'home_screen.dart';
import 'messages.dart';

class EmailOtpScreen extends StatefulWidget {
  const EmailOtpScreen({
    super.key,
    required this.name,
    required this.email,
    required this.password,
    required this.initialOtpHash,
  });

  final String name;
  final String email;
  final String password;
  final String initialOtpHash;

  @override
  State<EmailOtpScreen> createState() => _EmailOtpScreenState();
}

class _EmailOtpScreenState extends State<EmailOtpScreen> {
  static const int _maxAttempts = 5;
  static const int _cooldownSeconds = 60;

  final _otpCtrl = TextEditingController();
  String? _expectedOtpHash;
  late DateTime _expiresAt;
  int _wrongAttempts = 0;
  Timer? _cooldownTimer;
  int _resendCooldown = _cooldownSeconds;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _expectedOtpHash = widget.initialOtpHash;
    _expiresAt = DateTime.now().add(const Duration(minutes: 5));
    _startCooldown();
  }

  @override
  void dispose() {
    _otpCtrl.dispose();
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _resendCooldown = _cooldownSeconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_resendCooldown <= 1) {
        t.cancel();
        setState(() => _resendCooldown = 0);
      } else {
        setState(() => _resendCooldown--);
      }
    });
  }

  Future<void> _verifyAndCreate(String code) async {
    if (_busy) return;
    if (code.length < 6) {
      setState(() => _error = AppMessages.otpEnter6Digits);
      return;
    }
    if (_expectedOtpHash == null) {
      setState(() => _error = AppMessages.otpTooManyWrong);
      return;
    }
    if (DateTime.now().isAfter(_expiresAt)) {
      _expectedOtpHash = null;
      setState(() => _error = AppMessages.otpExpired);
      return;
    }

    final enteredHash = EmailOtpService.hashOtp(code);
    if (enteredHash != _expectedOtpHash) {
      _wrongAttempts++;
      _otpCtrl.clear();
      if (_wrongAttempts >= _maxAttempts) {
        _expectedOtpHash = null;
        setState(() => _error = AppMessages.otpTooManyWrong);
      } else {
        setState(
          () => _error =
              AppMessages.otpWrongWithRemaining(_maxAttempts - _wrongAttempts),
        );
      }
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final user = await FirebaseSession.registerWithEmail(
        widget.email,
        widget.password,
      );
      if (user != null && widget.name.isNotEmpty) {
        await user.updateDisplayName(widget.name);
      }
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (_) => false,
      );
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = AppMessages.authError(e);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = AppMessages.otpVerifyGenericError;
        });
      }
    }
  }

  Future<void> _resendOtp() async {
    if (_resendCooldown > 0 || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final newHash = await EmailOtpService.sendOtpAndReturnHash(
        toEmail: widget.email,
        toName: widget.name,
      );
      if (!mounted) return;
      setState(() {
        _expectedOtpHash = newHash;
        _wrongAttempts = 0;
        _expiresAt = DateTime.now().add(const Duration(minutes: 5));
        _busy = false;
      });
      _otpCtrl.clear();
      _startCooldown();
    } on EmailOtpException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = AppMessages.otpSendFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.pin_outlined,
                      size: 40,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Enter Email OTP',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'We sent a 6-digit OTP to',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.email,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: scheme.primary,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _otpCtrl,
                    autofocus: true,
                    enabled: !_busy && _expectedOtpHash != null,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 10,
                    ),
                    onChanged: (val) {
                      if (_error != null) setState(() => _error = null);
                      if (val.length == 6) {
                        _verifyAndCreate(val);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: '••••••',
                      counterText: '',
                      filled: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(color: scheme.error, fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _verifyAndCreate(_otpCtrl.text.trim()),
                      child: _busy
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: scheme.onSurfaceVariant,
                              ),
                            )
                          : const Text(
                              'Verify & Create Account',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: _resendCooldown > 0 || _busy ? null : _resendOtp,
                    child: Text(
                      _resendCooldown > 0
                          ? 'Resend OTP in ${_resendCooldown}s'
                          : 'Resend OTP',
                    ),
                  ),
                  TextButton(
                    onPressed:
                        _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Change email'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
