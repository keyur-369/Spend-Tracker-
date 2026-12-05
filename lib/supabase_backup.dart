import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';

class _BackupResult {
  const _BackupResult(this.message,
      {this.uploaded = false, this.retry = false});

  final String message;
  final bool uploaded;
  final bool retry;
}

class SupabaseBackup {
  static const url = String.fromEnvironment('SUPABASE_URL');
  static const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static const _expectedHost = 'xpaasvlpvwahgjcpodwx.supabase.co';
  static const _installationKey = 'spend_tracker_supabase_installation';
  static const _revisionKey = 'spend_tracker_supabase_snapshot_revision';
  static const _saveDelay = Duration(seconds: 2);
  static const _retryDelay = Duration(seconds: 30);

  static bool get enabled =>
      !kIsWeb &&
      url == 'https://$_expectedHost' &&
      key.startsWith('sb_publishable_');

  static User? get _user => enabled && Firebase.apps.isNotEmpty
      ? FirebaseAuth.instance.currentUser
      : null;

  static String? get currentOwner => _user?.uid;

  static Timer? _pendingTimer;
  static Future<_BackupResult>? _upload;

  static void schedulePending() => _schedule(_saveDelay);

  static void _schedule(Duration delay) {
    _pendingTimer?.cancel();
    if (currentOwner == null) return;
    _pendingTimer = Timer(delay, () {
      _pendingTimer = null;
      unawaited(_uploadPending());
    });
  }

  static Future<void> _uploadPending() async {
    final owner = currentOwner;
    if (owner == null) return;
    try {
      final pending = await DB.pendingBackup(await DB.db, owner);
      if (pending == null || currentOwner != owner) return;
      final result = await _startUpload();
      if (currentOwner != owner || _pendingTimer != null) return;
      if (result.retry) {
        _schedule(_retryDelay);
      } else if (result.uploaded) {
        // A save during the request can leave a newer snapshot pending.
        schedulePending();
      }
    } on Exception {
      if (currentOwner == owner && _pendingTimer == null) {
        _schedule(_retryDelay);
      }
    }
  }

  static Future<String> upload() async => (await _startUpload()).message;

  static Future<_BackupResult> _startUpload() =>
      _upload ??= _uploadSnapshot().whenComplete(() => _upload = null);

  static Future<_BackupResult> _uploadSnapshot() async {
    final user = _user;
    if (user == null) {
      return const _BackupResult('Sign in before uploading to Supabase.');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final token = await user.getIdTokenResult(true).timeout(
            const Duration(seconds: 15),
          );
      final idToken = token.token;
      if (idToken == null || token.claims?['role'] != 'authenticated') {
        return const _BackupResult(
            'This Firebase account needs Supabase access before uploading.');
      }

      final preferences = await SharedPreferences.getInstance();
      var installation = preferences.getString(_installationKey);
      if (installation == null) {
        final random = Random.secure();
        installation = _uuid(List.generate(16, (_) => random.nextInt(256)));
        if (!await preferences.setString(_installationKey, installation)) {
          return const _BackupResult(
              'Could not save the backup installation ID.',
              retry: true);
        }
      }
      final deviceId = installation;
      final revision = (preferences.getInt(_revisionKey) ?? 0) + 1;
      if (!await preferences.setInt(_revisionKey, revision)) {
        return const _BackupResult('Could not save the backup revision.',
            retry: true);
      }

      final database = await DB.db;
      final (generation, snapshot) = await database.transaction((txn) async {
        final generation = await DB.pendingBackup(txn, user.uid);
        final payments = await txn.query(
          'future_payments',
          where: 'owner_uid = ?',
          whereArgs: [user.uid],
        );
        return (
          generation,
          {
            'revision': revision,
            'txns': await txn.query('txns'),
            'payee_map': await txn.query('payee_map'),
            'bank_balances': await txn.query('bank_balances'),
            'future_payments': [
              for (final row in payments)
                {
                  'client_id': _paymentId(deviceId, row['id'] as int),
                  'legacy_local_id': row['id'],
                  'name': row['name'],
                  'amount_paise': row['amount_paise'],
                  'due_day': row['due_day'],
                  'paid': row['paid'] == 1,
                  'reminded': row['reminded'] == 1,
                },
            ],
          }
        );
      });

      final request = await client.postUrl(
        Uri.https(_expectedHost, '/rest/v1/rpc/upload_spend_tracker_snapshot'),
      );
      request.followRedirects = false;
      request.headers.set('apikey', key);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      request.headers.contentType = ContentType.json;
      if (currentOwner != user.uid) {
        return const _BackupResult('Account changed. Upload cancelled.');
      }
      request.write(
        jsonEncode({'installation': deviceId, 'snapshot': snapshot}),
      );

      final response = await request.close().timeout(
            const Duration(seconds: 35),
          );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (generation != null) {
          await DB.acknowledgeBackup(user.uid, generation);
        }
        return const _BackupResult('Supabase backup uploaded.', uploaded: true);
      }

      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
      try {
        final error = jsonDecode(body);
        if (error is Map && error['code'] == 'ST001') {
          return const _BackupResult(
              'This account already backs up from a different installation.');
        }
      } on FormatException {
        // An intermediary can return a plain-text error page.
      }
      final status = response.statusCode;
      return _BackupResult('Supabase upload failed (HTTP $status). Try again.',
          retry: status == 408 || status == 429 || status >= 500);
    } on FirebaseAuthException catch (error) {
      return _BackupResult(
        'Could not refresh your Firebase session. Try again online.',
        retry: error.code == 'network-request-failed' ||
            error.code == 'too-many-requests',
      );
    } on SocketException {
      return const _BackupResult('Could not reach Supabase. Try again online.',
          retry: true);
    } on TimeoutException {
      return const _BackupResult(
          'Supabase took too long to respond. Try again.',
          retry: true);
    } on Exception {
      return const _BackupResult('Supabase upload failed. Try again.',
          retry: true);
    } finally {
      client.close(force: true);
    }
  }

  static String _paymentId(String installation, int localId) {
    final bytes = sha256.convert(utf8.encode('$installation:$localId')).bytes;
    return _uuid(bytes.take(16).toList());
  }

  static String _uuid(List<int> bytes) {
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex =
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
