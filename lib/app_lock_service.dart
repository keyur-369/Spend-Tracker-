import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'messages.dart';
import 'widget_sync.dart';

class BiometricAuthResult {
  const BiometricAuthResult({required this.success, this.errorMessage});
  final bool success;
  final String? errorMessage;
}

class AppLockService {
  static const _prefEnabled = 'app_lock_enabled';
  static const _prefTimeoutSec = 'app_lock_timeout_sec';
  static const _prefAllowScreenshots = 'app_lock_allow_screenshots';
  static const _prefHideWidgetAmounts = 'app_lock_hide_widget_amounts';

  static const _keySalt = 'app_lock_pin_salt';
  static const _keyHash = 'app_lock_pin_hash';

  static const _securityChannel = MethodChannel('spend_tracker/security');
  static const _secureStorage = FlutterSecureStorage();
  static final _localAuth = LocalAuthentication();

  static final ValueNotifier<bool> locked = ValueNotifier<bool>(false);

  /// Set to true right before launching external system flows (file picker,
  /// Google Sign-In, etc.) so returning from them does not trigger App Lock.
  static bool skipNextLock = false;

  static bool _enabled = false;
  static int _timeoutSec = 0;
  static bool _allowScreenshots = false;
  static bool _hideWidgetAmounts = false;
  static DateTime? _pausedAt;
  static int _settingsPinFailures = 0;
  static DateTime? _settingsPinRetryAt;

  static bool get isEnabled => _enabled;
  static int get timeoutSeconds => _timeoutSec;
  static bool get allowScreenshots => _allowScreenshots;
  static bool get hideWidgetAmounts => _hideWidgetAmounts;

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_prefEnabled) ?? false;
    _timeoutSec = prefs.getInt(_prefTimeoutSec) ?? 0;
    _allowScreenshots = prefs.getBool(_prefAllowScreenshots) ?? false;
    _hideWidgetAmounts = prefs.getBool(_prefHideWidgetAmounts) ?? false;
    await applySecureFlag();
  }

  static Future<void> applySecureFlag() async {
    try {
      final shouldSecure = _enabled && !_allowScreenshots;
      await _securityChannel
          .invokeMethod<bool>('setSecureFlag', {'secure': shouldSecure});
    } catch (_) {}
  }

  static String _generateSaltHex() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _hashPin(String salt, String pin) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  static Future<void> savePin(String pin) async {
    final salt = _generateSaltHex();
    final hash = _hashPin(salt, pin);
    await _secureStorage.write(key: _keySalt, value: salt);
    await _secureStorage.write(key: _keyHash, value: hash);
  }

  static Future<bool> verifyPin(String pin) async {
    final salt = await _secureStorage.read(key: _keySalt);
    final storedHash = await _secureStorage.read(key: _keyHash);
    if (salt == null || storedHash == null) return false;
    return _hashPin(salt, pin) == storedHash;
  }

  static Future<({bool verified, int waitSeconds})> verifySettingsPin(
    String pin,
  ) async {
    final remaining = _settingsPinRetryAt?.difference(DateTime.now());
    if (remaining != null && remaining > Duration.zero) {
      return (
        verified: false,
        waitSeconds: (remaining.inMilliseconds / 1000).ceil()
      );
    }
    if (await verifyPin(pin)) {
      _settingsPinFailures = 0;
      _settingsPinRetryAt = null;
      return (verified: true, waitSeconds: 0);
    }
    if (++_settingsPinFailures >= 5) {
      _settingsPinFailures = 0;
      _settingsPinRetryAt = DateTime.now().add(const Duration(seconds: 30));
      return (verified: false, waitSeconds: 30);
    }
    return (verified: false, waitSeconds: 0);
  }

  static Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = value;
    await prefs.setBool(_prefEnabled, value);
    if (value) {
      // Default: block screenshots when lock is turned on
      if (!prefs.containsKey(_prefAllowScreenshots)) {
        _allowScreenshots = false;
        await prefs.setBool(_prefAllowScreenshots, false);
      }
    } else {
      locked.value = false;
      _settingsPinFailures = 0;
      _settingsPinRetryAt = null;
      await _secureStorage.delete(key: _keySalt);
      await _secureStorage.delete(key: _keyHash);
    }
    await applySecureFlag();
  }

  static Future<void> setTimeoutSeconds(int seconds) async {
    final prefs = await SharedPreferences.getInstance();
    _timeoutSec = seconds;
    await prefs.setInt(_prefTimeoutSec, seconds);
  }

  static Future<void> setAllowScreenshots(bool allow) async {
    final prefs = await SharedPreferences.getInstance();
    _allowScreenshots = allow;
    await prefs.setBool(_prefAllowScreenshots, allow);
    await applySecureFlag();
  }

  static Future<void> setHideWidgetAmounts(bool hide) async {
    final prefs = await SharedPreferences.getInstance();
    _hideWidgetAmounts = hide;
    await prefs.setBool(_prefHideWidgetAmounts, hide);
    await updateHomeWidget();
  }

  static Future<bool> isDeviceAuthAvailable() async {
    try {
      final canCheck = await _localAuth.canCheckBiometrics;
      final supported = await _localAuth.isDeviceSupported();
      return canCheck || supported;
    } catch (_) {
      return false;
    }
  }

  static Future<BiometricAuthResult> authenticateWithDevice({
    String reason = AppMessages.lockBiometricReason,
  }) async {
    try {
      final ok = await _localAuth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
      return BiometricAuthResult(success: ok);
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.noBiometricHardware:
        case LocalAuthExceptionCode.noCredentialsSet:
        case LocalAuthExceptionCode.noBiometricsEnrolled:
          return const BiometricAuthResult(
            success: false,
            errorMessage: AppMessages.lockNotEnrolled,
          );
        case LocalAuthExceptionCode.temporaryLockout:
        case LocalAuthExceptionCode.biometricLockout:
          return const BiometricAuthResult(
            success: false,
            errorMessage: AppMessages.lockSensorLocked,
          );
        case LocalAuthExceptionCode.userCanceled:
        case LocalAuthExceptionCode.systemCanceled:
        case LocalAuthExceptionCode.timeout:
          return const BiometricAuthResult(success: false);
        default:
          return const BiometricAuthResult(
            success: false,
            errorMessage: AppMessages.lockFailedGeneric,
          );
      }
    } catch (_) {
      return const BiometricAuthResult(
        success: false,
        errorMessage: AppMessages.lockFailedGeneric,
      );
    }
  }

  static void lockIfEnabledOnColdStart() {
    if (_enabled && FirebaseAuth.instance.currentUser != null) {
      locked.value = true;
    }
  }

  static void onAppPaused() {
    _pausedAt = DateTime.now();
  }

  static void onAppResumed() {
    if (skipNextLock) {
      skipNextLock = false;
      _pausedAt = null;
      return;
    }
    if (!_enabled || FirebaseAuth.instance.currentUser == null) return;
    final paused = _pausedAt;
    _pausedAt = null;
    if (paused == null) return;
    final elapsed = DateTime.now().difference(paused).inSeconds;
    if (elapsed >= _timeoutSec) {
      locked.value = true;
    }
  }

  static void unlock() {
    locked.value = false;
  }

  /// Clears stored PIN hash, lock setting, and privacy flags on sign-out.
  static Future<void> clearOnSignOut() async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = false;
    _timeoutSec = 0;
    _allowScreenshots = false;
    _hideWidgetAmounts = false;
    _pausedAt = null;
    skipNextLock = false;
    locked.value = false;

    await prefs.remove(_prefEnabled);
    await prefs.remove(_prefTimeoutSec);
    await prefs.remove(_prefAllowScreenshots);
    await prefs.remove(_prefHideWidgetAmounts);
    await _secureStorage.delete(key: _keySalt);
    await _secureStorage.delete(key: _keyHash);
    await applySecureFlag();
  }
}
