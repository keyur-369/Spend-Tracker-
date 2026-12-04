import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'messages.dart';

class EmailOtpException implements Exception {
  const EmailOtpException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Sends a 6-digit numeric OTP to an email address via EmailJS REST API.
/// Keys are injected at build time via `--dart-define-from-file=env.json`.
class EmailOtpService {
  static const String _serviceId =
      String.fromEnvironment('EMAILJS_SERVICE_ID');
  static const String _templateId =
      String.fromEnvironment('EMAILJS_TEMPLATE_ID');
  static const String _publicKey =
      String.fromEnvironment('EMAILJS_PUBLIC_KEY');

  static const int _maxPerHour = 5;
  static final Map<String, List<DateTime>> _sentHistory = {};

  static bool get isConfigured =>
      _serviceId.isNotEmpty &&
      _templateId.isNotEmpty &&
      _publicKey.isNotEmpty &&
      !_serviceId.startsWith('YOUR_') &&
      !_templateId.startsWith('YOUR_') &&
      !_publicKey.startsWith('YOUR_');

  static String hashOtp(String otp) =>
      sha256.convert(utf8.encode(otp.trim())).toString();

  static String _generateOtp() {
    final code = Random.secure().nextInt(900000) + 100000;
    return code.toString();
  }

  /// Generates a 6-digit OTP, enforces per-email hourly rate limits, sends
  /// it via EmailJS, and returns ONLY the SHA-256 hash of the OTP.
  static Future<String> sendOtpAndReturnHash({
    required String toEmail,
    String toName = '',
  }) async {
    if (!isConfigured) {
      throw const EmailOtpException(AppMessages.otpNotConfigured);
    }

    final normalizedEmail = toEmail.trim().toLowerCase();
    final now = DateTime.now();
    final cutoff = now.subtract(const Duration(hours: 1));
    final recent = (_sentHistory[normalizedEmail] ?? <DateTime>[])
        .where((t) => t.isAfter(cutoff))
        .toList();
    if (recent.length >= _maxPerHour) {
      _sentHistory[normalizedEmail] = recent;
      throw const EmailOtpException(AppMessages.otpRateLimited);
    }

    final otp = _generateOtp();
    final otpHash = hashOtp(otp);

    final client = HttpClient();
    try {
      final req = await client.postUrl(
        Uri.parse('https://api.emailjs.com/api/v1.0/email/send'),
      );
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set('origin', 'http://localhost');
      req.write(jsonEncode({
        'service_id': _serviceId,
        'template_id': _templateId,
        'user_id': _publicKey,
        'template_params': {
          'to_email': toEmail.trim(),
          'email': toEmail.trim(),
          'to_name': toName.trim().isEmpty ? 'User' : toName.trim(),
          'name': toName.trim().isEmpty ? 'User' : toName.trim(),
          'otp': otp,
          'passcode': otp,
        },
      }));

      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw const EmailOtpException(AppMessages.otpSendFailed);
      }

      recent.add(now);
      _sentHistory[normalizedEmail] = recent;
      return otpHash;
    } on EmailOtpException {
      rethrow;
    } catch (_) {
      throw const EmailOtpException(AppMessages.otpSendFailed);
    } finally {
      client.close();
    }
  }
}
