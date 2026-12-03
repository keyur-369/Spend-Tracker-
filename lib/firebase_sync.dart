import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sqflite/sqflite.dart';

import 'db.dart';
import 'widget_sync.dart';

/// Handles Firebase Authentication (Google Sign-In & Email/Password)
/// and per-user Cloud Firestore sync alongside local SQLite.
class CloudSync {
  static final _auth = FirebaseAuth.instance;
  static final _firestore = FirebaseFirestore.instance;

  static User? get currentUser => _auth.currentUser;
  static String? get uid => _auth.currentUser?.uid;

  static DocumentReference<Map<String, dynamic>>? get _userDoc {
    final id = uid;
    if (id == null) return null;
    return _firestore.collection('users').doc(id);
  }

  static String _docId(String raw) => Uri.encodeComponent(raw);

  /// Sign in with Google. Returns the signed-in [User] or null if cancelled.
  static Future<User?> signInWithGoogle() async {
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

  /// Send an SMS OTP to [phoneNumber] (E.164 format, e.g. +919876543210).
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

  /// Sign out and clear local SQLite cache so the next user has isolated data.
  static Future<void> signOut() async {
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await _auth.signOut();

    final d = await DB.db;
    await d.delete('txns');
    await d.delete('payee_map');
    await d.delete('bank_balances');
    await updateHomeWidget();
  }

  /// Two-way sync between local SQLite and `users/{uid}` in Cloud Firestore.
  static Future<void> syncAll() async {
    final userDoc = _userDoc;
    if (userDoc == null) return;

    final d = await DB.db;

    // 1. Pull cloud data into local SQLite
    final cloudTxns = await userDoc.collection('txns').get();
    final cloudRefs = <String>{};
    for (final doc in cloudTxns.docs) {
      final data = doc.data();
      final ref = (data['ref'] as String?) ?? doc.id;
      cloudRefs.add(ref);
      await d.insert(
        'txns',
        {
          'ref': ref,
          'amount': (data['amount'] as num?)?.toDouble() ?? 0.0,
          'type': data['type'] ?? 'debit',
          'party': data['party'] ?? '',
          'remark': data['remark'],
          'date': (data['date'] as num?)?.toInt() ?? 0,
          'account_key': data['account_key'],
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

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

    // 2. Push any local-only rows up to Firestore (e.g. created before login)
    final batch = _firestore.batch();
    var hasWrites = false;

    final localTxns = await d.query('txns');
    for (final row in localTxns) {
      final ref = row['ref'] as String;
      if (!cloudRefs.contains(ref)) {
        batch.set(userDoc.collection('txns').doc(_docId(ref)), {
          'ref': ref,
          'amount': row['amount'],
          'type': row['type'],
          'party': row['party'],
          'remark': row['remark'],
          'date': row['date'],
          'account_key': row['account_key'],
        });
        hasWrites = true;
      }
    }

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
        batch.set(userDoc.collection('bank_balances').doc(_docId(key)), {
          'account_key': row['account_key'],
          'month': row['month'],
          'bank_name': row['bank_name'],
          'opening': row['opening'],
          'closing': row['closing'],
        });
        hasWrites = true;
      }
    }

    if (hasWrites) {
      await batch.commit();
    }
    await updateHomeWidget();
  }

  static Future<void> pushTxn(Map<String, Object?> row) async {
    final userDoc = _userDoc;
    if (userDoc == null) return;
    final ref = row['ref'] as String;
    try {
      await userDoc.collection('txns').doc(_docId(ref)).set({
        'ref': ref,
        'amount': row['amount'],
        'type': row['type'],
        'party': row['party'],
        'remark': row['remark'],
        'date': row['date'],
        'account_key': row['account_key'],
      });
    } catch (_) {}
  }

  static Future<void> deleteTxn(String ref) async {
    final userDoc = _userDoc;
    if (userDoc == null) return;
    try {
      await userDoc.collection('txns').doc(_docId(ref)).delete();
    } catch (_) {}
  }

  static Future<void> pushRemark(String party, String remark) async {
    final userDoc = _userDoc;
    if (userDoc == null) return;
    try {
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
    } catch (_) {}
  }

  static Future<void> pushBankBalance(Map<String, Object?> row) async {
    final userDoc = _userDoc;
    if (userDoc == null) return;
    final key = '${row['account_key']}_${row['month']}';
    try {
      await userDoc.collection('bank_balances').doc(_docId(key)).set({
        'account_key': row['account_key'],
        'month': row['month'],
        'bank_name': row['bank_name'],
        'opening': row['opening'],
        'closing': row['closing'],
      });
    } catch (_) {}
  }
}
