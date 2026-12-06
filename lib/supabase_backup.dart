import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'local_sync.dart';

class _SyncProblem implements Exception {
  const _SyncProblem(this.message, {this.retry = false});
  final String message;
  final bool retry;
}

enum CloudPhase { waiting, syncing, offline, pending, failed, synced }

typedef CloudSnapshot = ({
  CloudPhase phase,
  int pending,
  int transactions,
  DateTime? lastSynced,
  bool needsAccountMigration
});

class SupabaseBackup {
  static const _host = 'xpaasvlpvwahgjcpodwx.supabase.co';
  // The publishable key is part of the mobile client. Firebase ID tokens and
  // Supabase RLS authorize every request.
  static const url =
      String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://$_host');
  static const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY',
      defaultValue: 'sb_publishable_o7ufFlU0ItAG_cR6iwaavw_9bD7rUWB');
  static const _firebaseProject = 'spend-tracker-107cd';
  static const _installationKey = 'spend_tracker_supabase_installation';
  static const _connectionTable = 'firebase_connection_checks';
  static const _network = EventChannel('spend_tracker/connectivity');
  static const _backupTables = {
    'txns': (
      columns: 'ref,amount,type,party,remark,date,account_key',
      order: 'ref'
    ),
    'payee_map': (columns: 'party,remark', order: 'party'),
    'bank_balances': (
      columns: 'account_key,month,bank_name,opening,closing',
      order: 'account_key,month'
    ),
    'future_payments': (
      columns: 'client_id,name,amount_paise,due_day,paid,reminded',
      order: 'client_id'
    ),
  };

  static Uri? get _endpoint => Uri.tryParse(url);
  static bool get enabled {
    final endpoint = _endpoint;
    return !kIsWeb &&
        endpoint != null &&
        endpoint.scheme == 'https' &&
        endpoint.host.endsWith('.supabase.co') &&
        endpoint.userInfo.isEmpty &&
        key.startsWith('sb_publishable_');
  }

  static User? get _user => enabled && Firebase.apps.isNotEmpty
      ? FirebaseAuth.instance.currentUser
      : null;
  static String? get currentOwner => _user?.uid;

  static final restoredData = ValueNotifier<int>(0);
  static StreamSubscription<dynamic>? _connectivity;
  static bool? _online;
  static Timer? _timer;
  static Future<void>? _running;
  static Future<String>? _installation;
  static bool _restorePending = false;
  static String? _verifiedOwner;
  static Duration _retryDelay = const Duration(seconds: 15);

  static final status = ValueNotifier<CloudSnapshot>((
    phase: CloudPhase.waiting,
    pending: 0,
    transactions: 0,
    lastSynced: null,
    needsAccountMigration: false,
  ));
  static bool _attempting = false;
  static bool _failed = false;
  static bool _needsAccountMigration = false;

  static void retry() {
    _restorePending = true;
    schedulePending(immediate: true);
  }

  static Future<void> _publishStatus(String owner) async {
    try {
      final database = await DB.db;
      final changes = (await database.rawQuery('''
        SELECT count(*) AS pending,
          COALESCE(sum(CASE WHEN table_name = 'txns' THEN 1 ELSE 0 END), 0) AS transactions
        FROM ${LocalSync.outbox} WHERE owner_uid = ?
      ''', [owner])).single;
      final saved = (await database.rawQuery('''
        SELECT max(last_synced) AS synced FROM ${LocalSync.setup} WHERE owner_uid = ?
      ''', [owner])).single['synced'] as int?;
      if (currentOwner != owner) return;
      final pending = changes['pending'] as int;
      status.value = (
        phase: _online == false
            ? CloudPhase.offline
            : _attempting
                ? CloudPhase.syncing
                : _failed
                    ? CloudPhase.failed
                    : pending > 0
                        ? CloudPhase.pending
                        : saved != null
                            ? CloudPhase.synced
                            : CloudPhase.waiting,
        pending: pending,
        transactions: changes['transactions'] as int,
        lastSynced:
            saved == null ? null : DateTime.fromMillisecondsSinceEpoch(saved),
        needsAccountMigration: _needsAccountMigration,
      );
    } catch (_) {
      if (currentOwner == owner) {
        status.value = (
          phase: CloudPhase.failed,
          pending: 0,
          transactions: 0,
          lastSynced: null,
          needsAccountMigration: false
        );
      }
    }
  }

  static void start() {
    if (!enabled) {
      debugPrint(
          'Spend Tracker sync skipped: Supabase is unavailable in this build.');
      return;
    }
    if (currentOwner == null) return;
    _restorePending = true;
    if (Platform.isAndroid) {
      _connectivity ??=
          _network.receiveBroadcastStream().listen((dynamic online) {
        final recovered = online == true && _online != true;
        _online = online == true;
        final owner = currentOwner;
        if (owner != null) unawaited(_publishStatus(owner));
        if (recovered) {
          _restorePending = true;
          schedulePending(immediate: true);
        }
      }, onError: (Object _) {
        _online = null;
        final owner = currentOwner;
        if (owner != null) unawaited(_publishStatus(owner));
      });
    }
    schedulePending(immediate: true);
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    unawaited(_connectivity?.cancel());
    _connectivity = null;
    _online = null;
    _restorePending = false;
    _verifiedOwner = null;
    _attempting = false;
    _failed = false;
    _needsAccountMigration = false;
    status.value = (
      phase: CloudPhase.waiting,
      pending: 0,
      transactions: 0,
      lastSynced: null,
      needsAccountMigration: false
    );
    _retryDelay = const Duration(seconds: 15);
  }

  static void schedulePending({bool immediate = false}) {
    final owner = currentOwner;
    if (owner == null) return;
    if (_timer?.isActive == true && !immediate) return;
    unawaited(_publishStatus(owner));
    _timer?.cancel();
    _timer = Timer(
        immediate ? Duration.zero : const Duration(milliseconds: 600), () {
      _timer = null;
      if (_running == null) {
        unawaited(_sync());
      } else {
        // The current request may belong to the account that just signed out.
        unawaited(
            _running!.whenComplete(() => schedulePending(immediate: true)));
      }
    });
  }

  static void _retryLater() {
    if (_timer != null || _online == false) return;
    _timer = Timer(_retryDelay, () {
      _timer = null;
      schedulePending(immediate: true);
    });
    _retryDelay = Duration(seconds: min(_retryDelay.inSeconds * 2, 120));
  }

  static Future<String> _device() => _installation ??= _loadInstallation();

  static Future<String> _loadInstallation() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final stored = preferences.getString(_installationKey);
      return await LocalSync.installation(stored, () {
        final random = Random.secure();
        return _uuid(List.generate(16, (_) => random.nextInt(256)));
      });
    } catch (_) {
      _installation = null;
      rethrow;
    }
  }

  static Future<void> _sync() =>
      _running ??= _run().whenComplete(() => _running = null);

  static Future<void> _run() async {
    final user = _user;
    if (user == null) return;
    final owner = user.uid;
    _attempting = true;
    unawaited(_publishStatus(owner));
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    var restoreStarted = false;
    var stage = 'opening the local sync database';
    try {
      final device = await _device();
      final database = await DB.db;
      if (currentOwner != owner) return;
      if (await DB.activeOwner(database) != owner) {
        throw const _SyncProblem(
            'SQLite ownership does not match the active Firebase session.');
      }
      // The upgrade seeds the outbox before token refresh or any online work.
      stage = 'queuing existing SQLite records';
      final state = await LocalSync.initialize(owner, device);
      if (state == null || _online == false) return;
      final restore = _restorePending || state['revision'] == 0;
      if (!restore &&
          state['phase'] == SyncSetup.complete.index &&
          state['inflight'] == null &&
          (await database.query(LocalSync.outbox,
                  columns: ['sequence'],
                  where: 'owner_uid = ?',
                  whereArgs: [owner],
                  limit: 1))
              .isEmpty) {
        return;
      }

      stage = 'obtaining a Firebase ID token';
      final token = await _accessToken(client, user);
      if (_verifiedOwner != owner) {
        stage = 'checking Supabase account access';
        await _recordConnection(client, user, token);
        if (currentOwner != owner) return;
        _verifiedOwner = owner;
      }

      stage = 'checking account schema';
      final financeSupported = await _financeSupported(client, user, token);
      var completed = false;
      if (restore) {
        stage = 'restoring from Supabase';
        _restorePending = false;
        restoreStarted = true;
        await _restore(client, user, token, device, financeSupported);
        completed = true;
        restoreStarted = false;
      }

      while (currentOwner == owner && _online != false) {
        stage = 'reading the SQLite outbox';
        final batch = await LocalSync.prepare(
            owner, device, (id) => _paymentId(device, id),
            financeSupported: financeSupported);
        if (batch != null &&
            !financeSupported &&
            batch.changes.any(_isFinanceChange)) {
          throw const _SyncProblem(
              'Account migration is required to resume this batch.');
        }
        if (batch == null) break;
        stage = 'uploading the sync batch';
        final response = await _request(
            client, user, token, 'POST', 'rpc/sync_spend_tracker_changes',
            payload: {
              'installation': device,
              'revision': batch.revision,
              'changes': batch.changes
            });
        final body = await _body(response);
        if (response.statusCode >= 300) {
          throw _supabaseFailure(
              'Incremental upload', response.statusCode, body);
        }
        stage = 'acknowledging the upload in SQLite';
        await LocalSync.acknowledge(owner, device, batch.revision, batch.ids);
        completed = true;
      }
      if (currentOwner == owner && _online != false) {
        final deferred = !financeSupported &&
            (await database.query(LocalSync.outbox,
                    columns: ['sequence'],
                    where: 'owner_uid = ?',
                    whereArgs: [owner],
                    limit: 1))
                .isNotEmpty;
        _needsAccountMigration = deferred;
        _failed = deferred;
        if (completed) {
          await database.update(LocalSync.setup,
              {'last_synced': DateTime.now().millisecondsSinceEpoch},
              where: 'owner_uid = ? AND installation = ?',
              whereArgs: [owner, device]);
        }
      }
      _retryDelay = const Duration(seconds: 15);
    } on _SyncProblem catch (error) {
      if (currentOwner == owner) {
        _failed = true;
        debugPrint('Spend Tracker sync failed while $stage. ${error.message}');
        if (error.retry) _retryLater();
      }
    } on FirebaseAuthException catch (error) {
      if (currentOwner == owner) {
        _failed = true;
        debugPrint('Spend Tracker sync failed while $stage '
            '(Firebase Auth: ${error.code}).');
        if (error.code == 'network-request-failed' ||
            error.code == 'too-many-requests') {
          _retryLater();
        }
      }
    } on Object catch (error) {
      if (currentOwner == owner) {
        _failed = true;
        debugPrint('Spend Tracker sync failed while $stage '
            '(${error.runtimeType}).');
        _retryLater();
      }
    } finally {
      if (restoreStarted && currentOwner == owner) _restorePending = true;
      client.close(force: true);
      if (currentOwner == owner) {
        _attempting = false;
        await _publishStatus(owner);
      }
    }
  }

  static Future<String> _accessToken(HttpClient client, User user) async {
    var cached =
        await user.getIdTokenResult().timeout(const Duration(seconds: 15));
    if (cached.claims?['role'] == 'authenticated' && cached.token != null) {
      return _validatedToken(user, cached);
    }
    cached =
        await user.getIdTokenResult(true).timeout(const Duration(seconds: 15));
    if (cached.claims?['role'] == 'authenticated' && cached.token != null) {
      return _validatedToken(user, cached);
    }
    final tokenWithoutRole = _validatedToken(user, cached);
    final request = await client.postUrl(Uri.https(
        'us-central1-$_firebaseProject.cloudfunctions.net',
        '/ensureSupabaseAccess'));
    if (currentOwner != user.uid) {
      request.abort();
      throw const _SyncProblem('Account changed. Sync cancelled.');
    }
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers
        .set(HttpHeaders.authorizationHeader, 'Bearer $tokenWithoutRole');
    request.write('{"data":{}}');
    final response = await request.close().timeout(const Duration(seconds: 20));
    await _body(response);
    if (response.statusCode != 200) {
      throw _SyncProblem(
          'Firebase ID token lacks role=authenticated and the claim function '
          'failed (HTTP ${response.statusCode}).',
          retry: _retryableStatus(response.statusCode));
    }
    final refreshed =
        await user.getIdTokenResult(true).timeout(const Duration(seconds: 15));
    if (refreshed.claims?['role'] != 'authenticated' ||
        refreshed.token == null) {
      throw const _SyncProblem(
          'Firebase ID token still lacks role=authenticated after refreshing.',
          retry: true);
    }
    return _validatedToken(user, refreshed);
  }

  static String _validatedToken(User user, IdTokenResult result) {
    final token = result.token;
    final claims = result.claims;
    if (currentOwner != user.uid) {
      throw const _SyncProblem('Account changed. Sync cancelled.');
    }
    if (token == null || claims == null) {
      throw const _SyncProblem('Firebase returned no usable ID token.');
    }
    if (claims['iss'] != 'https://securetoken.google.com/$_firebaseProject' ||
        claims['aud'] != _firebaseProject) {
      throw const _SyncProblem('Firebase ID token is for a different project.');
    }
    if (claims['sub'] != user.uid) {
      throw const _SyncProblem(
          'Firebase ID token does not belong to the active user.');
    }
    return token;
  }

  static Future<HttpClientResponse> _request(
    HttpClient client,
    User user,
    String token,
    String method,
    String path, {
    Map<String, String>? query,
    Object? payload,
    String? prefer,
  }) async {
    if (currentOwner != user.uid) {
      throw const _SyncProblem('Account changed. Sync cancelled.');
    }
    final request = await client.openUrl(method,
        _endpoint!.replace(path: '/rest/v1/$path', queryParameters: query));
    if (currentOwner != user.uid) {
      request.abort();
      throw const _SyncProblem('Account changed. Sync cancelled.');
    }
    request.followRedirects = false;
    request.headers.set('apikey', key);
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (prefer != null) request.headers.set('Prefer', prefer);
    if (payload != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(payload));
    }
    return request.close().timeout(const Duration(seconds: 35));
  }

  static Future<String> _body(HttpClientResponse response) => response
      .transform(utf8.decoder)
      .join()
      .timeout(const Duration(seconds: 15));

  static bool _retryableStatus(int status) =>
      status == 404 || status == 408 || status == 429 || status >= 500;

  static _SyncProblem _supabaseFailure(
      String operation, int status, String body) {
    String? code;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final rawCode = decoded['code'];
        if (rawCode is String &&
            RegExp(r'^(PGRST[0-9]{3}|[0-9A-Z]{5})$').hasMatch(rawCode)) {
          code = rawCode;
        }
      }
    } on FormatException {
      // Gateway errors sometimes have a non-JSON response.
    }
    // Error descriptions, details and hints can contain financial data. Log
    // only the validated machine code and a description defined by this app.
    final reason = switch ((status, code)) {
      (_, '42501') => 'database permission or row ownership rejected',
      (_, 'PT409') =>
        'installation revision conflicts with an acknowledged batch',
      (_, '22P02') => 'invalid record value type',
      (_, '22023') => 'invalid sync batch or record identifier',
      (_, '23502') => 'a required record field is missing',
      (_, '23503' || '23505' || '23514') =>
        'database constraint rejected the write',
      (_, 'PGRST202') => 'upload function missing from the API schema cache',
      (401, _) => 'Firebase token rejected',
      (403, _) => 'Supabase authorization rejected',
      _ => null,
    };
    final details = [
      'HTTP $status',
      if (code != null) code,
      if (reason != null) reason,
    ].join(', ');
    return _SyncProblem('$operation failed ($details).',
        retry: _retryableStatus(status));
  }

  static Future<void> _recordConnection(
      HttpClient client, User user, String token) async {
    final response = await _request(
        client, user, token, 'POST', _connectionTable,
        query: {'on_conflict': 'owner_uid'},
        payload: {'owner_uid': user.uid},
        prefer: 'resolution=ignore-duplicates,return=minimal');
    final body = await _body(response);
    if (response.statusCode >= 300) {
      throw _supabaseFailure(
          'Supabase connection check', response.statusCode, body);
    }
  }

  static Future<List<Rec>> _readRows(
    HttpClient client,
    User user,
    String token,
    String table, {
    required String columns,
    required String order,
    bool includeDeleted = false,
  }) async {
    final rows = <Rec>[];
    while (true) {
      final response =
          await _request(client, user, token, 'GET', table, query: {
        'owner_uid': 'eq.${user.uid}',
        if (!includeDeleted && table != 'finance_accounts')
          'deleted_at': 'is.null',
        'select': columns,
        'order': order,
        'limit': '200',
        'offset': '${rows.length}',
      });
      final body = await _body(response);
      if (response.statusCode >= 300) {
        throw _supabaseFailure(
            'Supabase backup read for $table', response.statusCode, body);
      }
      final page = (jsonDecode(body) as List).cast<Map<String, dynamic>>();
      if (page.isEmpty) return rows;
      rows.addAll(page);
    }
  }

  static Future<bool> _financeSupported(
      HttpClient client, User user, String token) async {
    final response =
        await _request(client, user, token, 'GET', 'finance_accounts', query: {
      'select': 'id',
      'limit': '1',
      'owner_uid': 'eq.${user.uid}',
    });
    final body = await _body(response);
    if (response.statusCode < 300) return true;
    if (response.statusCode == 404 &&
        (body.contains('PGRST205') || body.contains('42P01'))) {
      return false;
    }
    throw _supabaseFailure('Account storage check', response.statusCode, body);
  }

  static bool _isFinanceChange(Object? change) {
    final entry = change as Map;
    final row = entry['row'] as Map;
    return entry['table'] == 'finance_accounts' ||
        row['finance_account_id'] != null ||
        row['transfer_account_id'] != null;
  }

  static Future<void> _restore(HttpClient client, User user, String token,
      String device, bool financeSupported) async {
    final tables = {
      ..._backupTables,
      if (financeSupported)
        'finance_accounts': (
          columns:
              'id,name,kind,opening_paise,icon,color,created_ms,updated_ms,archived',
          order: 'id',
        ),
    };
    final reads = await Future.wait([
      for (final entry in tables.entries)
        _readRows(
          client,
          user,
          token,
          entry.key,
          columns: entry.value.columns +
              (financeSupported && entry.key == 'txns'
                  ? ',finance_account_id,transfer_account_id,deleted_at'
                  : '') +
              (financeSupported && entry.key == 'payee_map'
                  ? ',deleted_at'
                  : ''),
          order: entry.value.order,
          includeDeleted: financeSupported &&
              (entry.key == 'txns' || entry.key == 'payee_map'),
        ),
    ]);
    if (reads.every((rows) => rows.isEmpty)) return;
    final cloud = Map.fromIterables(tables.keys, reads);
    final restored =
        await DB.mergeBackup(user.uid, cloud, (id) => _paymentId(device, id));
    if (restored > 0) restoredData.value++;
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
