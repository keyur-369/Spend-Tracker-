import 'package:firebase_auth/firebase_auth.dart';

/// Centralized user-facing messages in plain English.
class AppMessages {
  // Empty states
  static const emptyMonthTitle = 'No entries yet';
  static const emptyMonthBody =
      'Add your first spend or import a bank statement.';
  static String emptySpecificMonth(String monthYear) =>
      'No entries in $monthYear';
  static const emptyFilterTitle = 'Nothing here';
  static const emptySpentBody = 'No spent entries in this month yet.';
  static const emptyReceivedBody = 'No received entries in this month yet.';
  static const emptyUntaggedBody = 'All caught up! Every entry has a remark.';
  static const emptySearchTitle = 'No match found';
  static const emptySearchBody = 'No entries match this filter.';
  static const emptyBankHint = 'Import a statement to see your bank balance.';

  // PDF import messages
  static const pdfParsing = 'Reading bank statement...';
  static const pdfWrongPassword = 'Wrong password. Please try again.';
  static const pdfNeedsPassword =
      'This PDF is password protected. Enter its password.';
  static const pdfUnsupported =
      "We couldn't read transactions from this PDF. Try downloading the statement again from your bank.";
  static const pdfCorrupted = "This file couldn't be opened.";
  static const pdfTooManyAttempts =
      'Too many wrong password attempts. Please try again.';

  // SMS & Manual entry messages
  static const smsNotFound =
      'No UPI payment found in this text. Paste the full bank SMS.';
  static const enterValidAmount = 'Enter a valid amount';
  static const enterRemark = 'Enter a remark';

  // Email OTP messages
  static const otpNotConfigured =
      'Email service is not configured. Please try Google Sign-In.';
  static const otpRateLimited =
      'Too many OTP requests. Please wait an hour before trying again.';
  static const otpSendFailed =
      'Could not send OTP right now. Check your internet and try again.';
  static const otpEnter6Digits = 'Enter the 6-digit OTP.';
  static const otpExpired = 'OTP expired. Please request a new code.';
  static const otpTooManyWrong =
      'Too many wrong attempts. Please request a new OTP.';
  static String otpWrongWithRemaining(int remaining) =>
      'Incorrect OTP. $remaining ${remaining == 1 ? 'attempt' : 'attempts'} left.';
  static const otpVerifyGenericError =
      'Could not create your account right now. Please try again.';

  // Monthly report messages
  static String reportEmptyMonth(String monthYear) =>
      'No entries in $monthYear, so there is no report to create.';
  static const reportGenerating = 'Building monthly report...';
  static const reportBuildError =
      'Could not create the report right now. Please try again.';
  static const reportSaveFailed = 'Could not save the report to your phone.';
  static const reportShareFailed = 'Could not open the share sheet right now.';
  static const reportSaved = 'Report saved';
  static const reportReadyTitle = 'Report ready';
  static String reportReadyBody(String monthLabel) =>
      'Your $monthLabel monthly report is ready to view or share.';

  // App Lock & Security messages
  static const lockTitle = 'Spend Tracker';
  static const lockSubtitle = 'Enter your PIN or use biometrics to unlock';
  static const lockBiometricReason = 'Authenticate to unlock Spend Tracker';
  static const lockConfirmReason = 'Confirm your identity to update App Lock';
  static const lockNotEnrolled =
      'Set up a fingerprint or screen lock in your phone settings first.';
  static const lockSensorLocked =
      'Biometric sensor is temporarily locked. Use your PIN instead.';
  static const lockFailedGeneric =
      'Could not authenticate. Please use your PIN.';
  static const lockUsePin = 'Use PIN';
  static const lockUseBiometrics = 'Use Biometrics';
  static const lockForgotPin = 'Forgot PIN?';
  static const lockForgotTitle = 'Forgot PIN?';
  static const lockForgotBody =
      'To reset your PIN, you need to sign out. Your data is backed up in the cloud and will sync back when you sign in again.';
  static const lockWrongPin = 'Incorrect PIN. Try again.';
  static String lockCountdown(int seconds) =>
      'Too many attempts. Try again in ${seconds}s.';
  static const lockPinCreateTitle = 'Create 4-digit PIN';
  static const lockPinConfirmTitle = 'Confirm 4-digit PIN';
  static const lockPinMismatch = 'PINs do not match. Try again.';
  static const lockPinUpdated = 'App PIN updated';
  static const lockEnabled = 'App lock enabled';
  static const lockDisabled = 'App lock turned off';
  static const lockWidgetHiddenRemark = 'Amounts hidden';

  // Auth error mapper
  static String authError(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'wrong-password':
        case 'invalid-credential':
          return 'Incorrect email or password.';
        case 'user-not-found':
          return 'No account found with this email.';
        case 'email-already-in-use':
          return 'An account already exists with this email.';
        case 'account-exists-with-different-credential':
          return 'Sign in with your original method, then link Google in Settings.';
        case 'credential-already-in-use':
          return 'This Google account is already linked to a different Spend Tracker account.';
        case 'provider-already-linked':
          return 'A Google account is already linked to this Spend Tracker account.';
        case 'google-email-mismatch':
          return 'Choose the Google account with the same email as this Spend Tracker account.';
        case 'google-link-session-changed':
          return 'Your signed-in account changed. Open Settings again to link Google.';
        case 'google-app-configuration':
          return 'Google sign-in is unavailable in this app build.';
        case 'google-device-unavailable':
          return 'Google sign-in is unavailable on this device.';
        case 'google-sign-in-interrupted':
          return 'The Google account picker was interrupted. Try again.';
        case 'google-invalid-credential':
          return 'Google didn’t return a valid sign-in credential. Choose your Google account again.';
        case 'google-sign-in-failed':
          return 'Google sign-in couldn’t complete. Try again.';
        case 'requires-recent-login':
          return 'Sign in again with your current method, then link Google in Settings.';
        case 'weak-password':
          return 'Choose a stronger password (6+ characters).';
        case 'invalid-email':
          return 'Enter a valid email address.';
        case 'network-request-failed':
          return 'No internet connection. Check your network and try again.';
        case 'too-many-requests':
          return 'Too many attempts. Please wait a bit and try again.';
        case 'user-disabled':
          return 'This account has been disabled.';
        case 'operation-not-allowed':
          return 'This sign-in method is currently unavailable.';
        default:
          return 'Could not sign in right now. Please try again.';
      }
    }
    return 'Something went wrong. Please try again.';
  }
}
