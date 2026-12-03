import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Sends a 6-digit numeric OTP to an email address via EmailJS REST API
/// (free tier, no Firebase Blaze plan required).
///
/// Setup at https://www.emailjs.com/ :
/// 1. Add an Email Service (e.g. Gmail) -> copy Service ID
/// 2. Create an Email Template using variables {{to_email}}, {{otp}}, {{to_name}} -> copy Template ID
/// 3. Account -> API Keys -> copy Public Key (and enable non-browser API in Account -> Security if needed)
class EmailOtpService {
  static const String serviceId = 'service_3xduwkm';
  static const String templateId = 'template_o69hx0f';
  static const String publicKey = 'AGWeZE2s_-D7X-6w4';

  static bool get isConfigured =>
      !serviceId.startsWith('YOUR_') &&
      !templateId.startsWith('YOUR_') &&
      !publicKey.startsWith('YOUR_');

  static String generateOtp() {
    final code = Random.secure().nextInt(900000) + 100000;
    return code.toString();
  }

  static Future<void> sendOtp({
    required String toEmail,
    required String otp,
    String toName = '',
  }) async {
    if (!isConfigured) {
      throw StateError(
        'EmailJS keys not configured in lib/email_otp_service.dart',
      );
    }

    final client = HttpClient();
    try {
      final req = await client.postUrl(
        Uri.parse('https://api.emailjs.com/api/v1.0/email/send'),
      );
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set('origin', 'http://localhost');
      req.write(jsonEncode({
        'service_id': serviceId,
        'template_id': templateId,
        'user_id': publicKey,
        'template_params': {
          'to_email': toEmail,
          'email': toEmail,
          'to_name': toName.isEmpty ? 'User' : toName,
          'name': toName.isEmpty ? 'User' : toName,
          'otp': otp,
          'passcode': otp,
        },
      }));

      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('EmailJS error (${res.statusCode}): $body');
      }
    } finally {
      client.close();
    }
  }
}
