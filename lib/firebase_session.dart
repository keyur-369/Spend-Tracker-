import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'app_lock_service.dart';
import 'db.dart';
import 'future_payments.dart';
import 'supabase_backup.dart';
import 'widget_sync.dart';

/// Firebase provides the app's sign-in and account identity.
class FirebaseSession {
  static final _auth = FirebaseAuth.instance;
  static final _google = GoogleSignIn.instance;
  static final _initializeGoogle = _google.initialize();

  static User? get currentUser =>
      Firebase.apps.isEmpty ? null : _auth.currentUser;
  static String? get uid => currentUser?.uid;

  static Future<User?> _activate(User? user) async {
    if (user != null) {
      await DB.activateAccount(user.uid);
    }
    return user;
  }

  /// Sign in with Google. Returns the signed-in [User] or null if cancelled.
  static Future<User?> signInWithGoogle({
    required Future<String?> Function(String email) confirmPassword,
  }) async {
    final google = await _googleCredential();
    if (google == null) return null;
    try {
      final result = await _auth.signInWithCredential(google.credential);
      return _activate(result.user);
    } on FirebaseAuthException catch (error) {
      if (error.code == 'invalid-credential') {
        throw FirebaseAuthException(code: 'google-invalid-credential');
      }
      if (error.code != 'account-exists-with-different-credential') rethrow;
      final password = await confirmPassword(google.email);
      if (password == null) return null;
      final result = await _auth.signInWithEmailAndPassword(
          email: google.email, password: password);
      final existing = result.user!;
      try {
        await _linkGoogle(existing, google);
      } catch (_) {
        await _auth.signOut();
        rethrow;
      }
      return _activate(existing);
    }
  }

  static Future<bool> linkGoogleToCurrentAccount() async {
    final user = currentUser;
    if (user == null) return false;
    final google = await _googleCredential();
    if (google == null) return false;
    await _linkGoogle(user, google);
    return true;
  }

  static Future<void> _linkGoogle(
      User user, ({String email, AuthCredential credential}) google) async {
    if (currentUser?.uid != user.uid) {
      throw FirebaseAuthException(code: 'google-link-session-changed');
    }
    if (user.email?.trim().toLowerCase() != google.email.trim().toLowerCase()) {
      throw FirebaseAuthException(code: 'google-email-mismatch');
    }
    try {
      await user.linkWithCredential(google.credential);
    } on FirebaseAuthException catch (error) {
      if (error.code == 'invalid-credential') {
        throw FirebaseAuthException(code: 'google-invalid-credential');
      }
      if (error.code != 'provider-already-linked') rethrow;
      await user.reload();
      final active = currentUser;
      if (active == null ||
          active.uid != user.uid ||
          !active.providerData.any((info) =>
              info.providerId == GoogleAuthProvider.PROVIDER_ID &&
              info.email?.trim().toLowerCase() ==
                  google.email.trim().toLowerCase())) {
        rethrow;
      }
    }
  }

  static Future<({String email, AuthCredential credential})?>
      _googleCredential() async {
    try {
      await _initializeGoogle;
      if (!_google.supportsAuthenticate()) {
        throw FirebaseAuthException(code: 'google-device-unavailable');
      }
      final skipLock = currentUser != null;
      if (skipLock) AppLockService.skipNextLock = true;
      try {
        final account = await _google.authenticate();
        final idToken = account.authentication.idToken;
        if (idToken == null || idToken.isEmpty) {
          throw FirebaseAuthException(code: 'google-invalid-credential');
        }
        return (
          email: account.email,
          credential: GoogleAuthProvider.credential(idToken: idToken),
        );
      } finally {
        if (skipLock) AppLockService.skipNextLock = false;
      }
    } on GoogleSignInException catch (error) {
      debugPrint('Google account picker: ${error.code.name}');
      if (error.code == GoogleSignInExceptionCode.canceled) return null;
      throw FirebaseAuthException(
          code: switch (error.code) {
        GoogleSignInExceptionCode.clientConfigurationError =>
          'google-app-configuration',
        GoogleSignInExceptionCode.providerConfigurationError =>
          'google-device-unavailable',
        GoogleSignInExceptionCode.uiUnavailable ||
        GoogleSignInExceptionCode.interrupted =>
          'google-sign-in-interrupted',
        GoogleSignInExceptionCode.userMismatch => 'google-email-mismatch',
        _ => 'google-sign-in-failed',
      });
    }
  }

  /// Sign in with email and password.
  static Future<User?> signInWithEmail(String email, String password) async {
    final res = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    return _activate(res.user);
  }

  /// Create a new account with email and password.
  static Future<User?> registerWithEmail(String email, String password) async {
    final res = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    return _activate(res.user);
  }

  /// Send an SMS OTP to [phoneNumber] (E.164 format).
  static Future<void> verifyPhoneNumber({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(FirebaseAuthException e) onFailed,
    required void Function(User? user) onAutoVerified,
    int? forceResendingToken,
  }) async {
    await _auth.verifyPhoneNumber(
      phoneNumber: phoneNumber.trim(),
      forceResendingToken: forceResendingToken,
      verificationCompleted: (credential) async {
        final res = await _auth.signInWithCredential(credential);
        onAutoVerified(await _activate(res.user));
      },
      verificationFailed: onFailed,
      codeSent: onCodeSent,
      codeAutoRetrievalTimeout: (_) {},
    );
  }

  /// Verify the SMS OTP [smsCode] and sign in.
  static Future<User?> signInWithPhoneOtp(
    String verificationId,
    String smsCode,
  ) async {
    final cred = PhoneAuthProvider.credential(
      verificationId: verificationId,
      smsCode: smsCode.trim(),
    );
    final res = await _auth.signInWithCredential(cred);
    return _activate(res.user);
  }

  static Future<void> signOut() async {
    try {
      await _initializeGoogle;
      await _google.signOut();
    } catch (_) {}
    await _auth.signOut();
    SupabaseBackup.stop();
    await DB.activateAccount(null);
    await FuturePayments.signOut();
    await clearHomeWidget();
    await AppLockService.clearOnSignOut();
  }
}
