import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sqflite/sqflite.dart';

import 'app_lock_service.dart';
import 'db.dart';
import 'future_payments.dart';
import 'messages.dart';
import 'widget_sync.dart';

enum SyncState { idle, syncing, synced, offline, failed }

class SyncResult {
  const SyncResult({required this.ok, this.isOffline = false});
  final bool ok;
  final bool isOffline;
}

/// Handles Firebase Authentication and per-user Cloud Firestore sync
/// alongside local SQLite, queuing failed writes for automatic retry.
class CloudSync {
  static final _auth = FirebaseAuth.instance;
  static final _firestore = FirebaseFirestore.instance;

  static final _syncState = ValueNotifier(SyncState.idle);

  static ValueListenable<SyncState> get syncState => _syncState;
  static SyncState get state => _syncState.value;
  static set state(SyncState value) => _syncState.value = value;
  static DateTime? lastSyncedAt;

  static final Map<String, Map<String, Object?>> _pendingTxns = {};
  static final Map<String, String> _pendingRemarks = {};
  static final Map<String, Map<String, Object?>> _pendingBalances = {};

  static User? get currentUser => _auth.currentUser;
  static String? get uid => _auth.currentUser?.uid;

  static DocumentReference<Map<String, dynamic>>? get _userDoc {
    final id = uid;
    if (id == null) return null;
    return _firestore.collection('users').doc(id);
  }

  static String _docId(String raw) => Uri.encodeComponent(raw);

  static String get statusText {
    if (state == SyncState.syncing) return 'Syncing...';
    if (state == SyncState.offline || state == SyncState.failed) {
      return AppMessages.syncFailedMenu;
    }
    if (lastSyncedAt != null) return AppMessages.lastSyncedAgo(lastSyncedAt!);
    return AppMessages.syncNotYet;
  }

  static Future<bool> _hasInternet() async {
    try {
      final result = await InternetAddress.lookup('firestore.googleapis.com')
          .timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static bool _isOfflineError(Object e) {
    if (e is SocketException || e is TimeoutException) return true;
    if (e is FirebaseException) {
      return e.code == 'unavailable' || e.code == 'network-request-failed';
    }
    return false;
  }

  /// Sign in with Google. Returns the signed-in [User] or null if cancelled.
  static Future<User?> signInWithGoogle() async {
    AppLockService.skipNextLock = true;
    final googleUser = await GoogleSignIn().signIn();
    if (googleUser == null) return null;

    final googleAuth = await googleUser.authentication;
    final cred = GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );
    final res = await _auth.signInWithCredential(cred);
    return res.user;
  }

  /// Sign in with email and password.
  static Future<User?> signInWithEmail(String email, String password) async {
    final res = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    return res.user;
  }

  /// Create a new account with email and password.
  static Future<User?> registerWithEmail(String email, String password) async {
    final res = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    return res.user;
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
        onAutoVerified(res.user);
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
    return res.user;
  }

  /// Sign out and clear local SQLite cache + widget data so the next user
  /// sees nothing from the previous account.
  static Future<void> signOut() async {
    final owner = uid;
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await _auth.signOut();
    await FuturePayments.signOut();

    _pendingTxns.clear();
    _pendingRemarks.clear();
    _pendingBalances.clear();
    lastSyncedAt = null;
    state = SyncState.idle;

    await DB.clearSignedOutCache(owner);
    await clearHomeWidget();
    await AppLockService.clearOnSignOut();
  }

  /// Flushes queued failed writes and performs two-way sync with Firestore.
  static Future<SyncResult> syncAll() async {
    final userDoc = _userDoc;
    if (userDoc == null) return const SyncResult(ok: true);

    state = SyncState.syncing;
    if (!await _hasInternet()) {
      state = SyncState.offline;
      return const SyncResult(ok: false, isOffline: true);
    }

    try {
      // Flush any queued offline writes first
      await _flushEntryDeletions(userDoc);
      for (final entry in _pendingTxns.entries.toList()) {
        await userDoc
            .collection('txns')
            .doc(_docId(entry.key))
            .set(_txnPayload(entry.value));
        _pendingTxns.remove(entry.key);
      }
      for (final entry in _pendingRemarks.entries.toList()) {
        await _applyRemoteRemark(userDoc, entry.key, entry.value);
        _pendingRemarks.remove(entry.key);
      }
      for (final entry in _pendingBalances.entries.toList()) {
        await userDoc
            .collection('bank_balances')
            .doc(_docId(entry.key))
            .set(_balancePayload(entry.value));
        _pendingBalances.remove(entry.key);
      }

      final d = await DB.db;

      // 1. Pull cloud data into local SQLite
      final cloudTxns = await userDoc.collection('txns').get();
      final cloudRefs = <String>{};
      final cloudEntries = <Rec>[];
      for (final doc in cloudTxns.docs) {
        final data = doc.data();
        final ref = (data['ref'] as String?) ?? doc.id;
        cloudRefs.add(ref);
        cloudEntries.add({
          'ref': ref,
          'amount': (data['amount'] as num?)?.toDouble() ?? 0.0,
          'type': data['type'] ?? 'debit',
          'party': data['party'] ?? '',
          'remark': data['remark'],
          'date': (data['date'] as num?)?.toInt() ?? 0,
          'account_key': data['account_key'],
        });
      }
      await DB.restoreFirestoreEntries(userDoc.id, cloudEntries);

      final cloudPayees = await userDoc.collection('payee_map').get();
      final cloudParties = <String>{};
      for (final doc in cloudPayees.docs) {
        final data = doc.data();
        final party = data['party'] as String?;
        final remark = data['remark'] as String?;
        if (party != null && remark != null) {
          cloudParties.add(party);
          await d.insert(
            'payee_map',
            {'party': party, 'remark': remark},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      final cloudBalances = await userDoc.collection('bank_balances').get();
      final cloudBalanceIds = <String>{};
      for (final doc in cloudBalances.docs) {
        final data = doc.data();
        final accountKey = data['account_key'] as String?;
        final month = (data['month'] as num?)?.toInt();
        if (accountKey != null && month != null) {
          cloudBalanceIds.add('${accountKey}_$month');
          await d.insert(
            'bank_balances',
            {
              'account_key': accountKey,
              'month': month,
              'bank_name': data['bank_name'] ?? '',
              'opening': (data['opening'] as num?)?.toDouble() ?? 0.0,
              'closing': (data['closing'] as num?)?.toDouble() ?? 0.0,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      // 2. Push any local-only rows up to Firestore
      final batch = _firestore.batch();
      var hasWrites = false;

      final localPayees = await d.query('payee_map');
      for (final row in localPayees) {
        final party = row['party'] as String;
        if (!cloudParties.contains(party)) {
          batch.set(userDoc.collection('payee_map').doc(_docId(party)), {
            'party': party,
            'remark': row['remark'],
          });
          hasWrites = true;
        }
      }

      final localBalances = await d.query('bank_balances');
      for (final row in localBalances) {
        final key = '${row['account_key']}_${row['month']}';
        if (!cloudBalanceIds.contains(key)) {
          batch.set(
            userDoc.collection('bank_balances').doc(_docId(key)),
            _balancePayload(row),
          );
          hasWrites = true;
        }
      }

      final localTxns = await d.query('txns');
      for (final row in localTxns) {
        final ref = row['ref'] as String;
        if (!cloudRefs.contains(ref)) {
          batch.set(
              userDoc.collection('txns').doc(_docId(ref)), _txnPayload(row));
          hasWrites = true;
        }
      }

      if (hasWrites) {
        await batch.commit();
      }
      await updateHomeWidget();
      lastSyncedAt = DateTime.now();
      state = SyncState.synced;
      return const SyncResult(ok: true);
    } catch (e) {
      final offline = _isOfflineError(e) || !await _hasInternet();
      state = offline ? SyncState.offline : SyncState.failed;
      return SyncResult(ok: false, isOffline: offline);
    }
  }

  static Map<String, Object?> _txnPayload(Map<String, Object?> row) => {
        'ref': row['ref'],
        'amount': row['amount'],
        'type': row['type'],
        'party': row['party'],
        'remark': row['remark'],
        'date': row['date'],
        'account_key': row['account_key'],
      };

  static Map<String, Object?> _balancePayload(Map<String, Object?> row) => {
        'account_key': row['account_key'],
        'month': row['month'],
        'bank_name': row['bank_name'],
        'opening': row['opening'],
        'closing': row['closing'],
      };

  static Future<void> _applyRemoteRemark(
    DocumentReference<Map<String, dynamic>> userDoc,
    String party,
    String remark,
  ) async {
    await userDoc.collection('payee_map').doc(_docId(party)).set({
      'party': party,
      'remark': remark,
    });
    final snap = await userDoc
        .collection('txns')
        .where('party', isEqualTo: party)
        .get();
    if (snap.docs.isNotEmpty) {
      final batch = _firestore.batch();
      for (final doc in snap.docs) {
        batch.update(doc.reference, {'remark': remark});
      }
      await batch.commit();
    }
  }

  static Future<void> pushTxn(Map<String, Object?> row) async {
    final userDoc = _userDoc;
    if (userDoc == null) return;
    final ref = row['ref'] as String;
    try {
      await userDoc.collection('txns').doc(_docId(ref)).set(_txnPayload(row));
      _pendingTxns.remove(ref);
    } catch (_) {
      _pendingTxns[ref] = Map<String, Object?>.from(row);
      state = SyncState.offline;
    }
  }

  static Future<void> pushEntryDeletions(String owner, Set<String> refs) async {
    final userDoc = _userDoc;
    if (userDoc == null || userDoc.id != owner) return;
    for (final ref in refs) {
      _pendingTxns.remove(ref);
    }
    try {
      await _flushEntryDeletions(userDoc);
    } catch (_) {
      if (uid == owner) state = SyncState.offline;
    }
  }

  static Future<void> _flushEntryDeletions(
      DocumentReference<Map<String, dynamic>> userDoc) async {
    while (uid == userDoc.id) {
      final refs = await DB.pendingEntryDeletions(userDoc.id, 400);
      if (refs.isEmpty || uid != userDoc.id) return;
      final batch = _firestore.batch();
      for (final ref in refs) {
        _pendingTxns.remove(ref);
        batch.delete(userDoc.collection('txns').doc(_docId(ref)));
      }
      await batch.commit();
      await DB.acknowledgeEntryDeletions(userDoc.id, refs);
    }
  }

  static Future<void> pushRemark(String party, String remark) async {
    final userDoc = _userDoc;
    if (userDoc == null) return;
    try {
      await _applyRemoteRemark(userDoc, party, remark);
      _pendingRemarks.remove(party);
    } catch (_) {
      _pendingRemarks[party] = remark;
      state = SyncState.offline;
    }
  }

  static Future<void> pushBankBalance(Map<String, Object?> row) async {
    final userDoc = _userDoc;
    if (userDoc == null) return;
    final key = '${row['account_key']}_${row['month']}';
    try {
      await userDoc
          .collection('bank_balances')
          .doc(_docId(key))
          .set(_balancePayload(row));
      _pendingBalances.remove(key);
    } catch (_) {
      _pendingBalances[key] = Map<String, Object?>.from(row);
      state = SyncState.offline;
    }
  }
}
