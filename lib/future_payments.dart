import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'db.dart';

class FuturePayment {
  const FuturePayment({
    required this.id,
    required this.name,
    required this.amountPaise,
    required this.dueDate,
    required this.paid,
    required this.reminded,
  });

  factory FuturePayment.fromRow(Rec row) {
    final day = row['due_day'] as int;
    return FuturePayment(
      id: row['id'] as int,
      name: row['name'] as String,
      amountPaise: row['amount_paise'] as int,
      dueDate: DateTime(day ~/ 10000, day ~/ 100 % 100, day % 100),
      paid: row['paid'] == 1,
      reminded: row['reminded'] == 1,
    );
  }

  final int id;
  final String name;
  final int amountPaise;
  final DateTime dueDate;
  final bool paid;
  final bool reminded;

  static int dayKey(DateTime date) =>
      date.year * 10000 + date.month * 100 + date.day;

  static DateTime nextMonth(DateTime now) => DateTime(now.year, now.month + 1);

  static int nextMonthTotal(Iterable<FuturePayment> payments, DateTime now) {
    final month = nextMonth(now);
    return payments
        .where((p) =>
            !p.paid &&
            p.dueDate.year == month.year &&
            p.dueDate.month == month.month)
        .fold(0, (total, p) => total + p.amountPaise);
  }

  static String formatAmount(int paise) => NumberFormat.currency(
        locale: 'en_IN',
        symbol: '₹',
        decimalDigits: paise % 100 == 0 ? 0 : 2,
      ).format(paise / 100);
}

class FuturePayments {
  static const _table = 'future_payments';
  static const _channel = MethodChannel('spend_tracker/payment_reminders');

  static Future<List<FuturePayment>> list(String owner) async {
    final rows = await (await DB.db).query(
      _table,
      where: 'owner_uid = ?',
      whereArgs: [owner],
      orderBy: 'paid ASC, due_day ASC, id ASC',
    );
    return rows.map(FuturePayment.fromRow).toList();
  }

  static Future<void> save(
    String owner, {
    FuturePayment? payment,
    required String name,
    required int amountPaise,
    required DateTime dueDate,
  }) async {
    final dueDay = FuturePayment.dayKey(dueDate);
    final values = {
      'name': name,
      'amount_paise': amountPaise,
      'due_day': dueDay,
    };
    if (payment == null) {
      await DB.writeBackupChange(
        (db) => db.insert(_table, {...values, 'owner_uid': owner}),
        expectedOwner: owner,
      );
    } else {
      final reschedule = FuturePayment.dayKey(payment.dueDate) != dueDay;
      await DB.writeBackupChange(
          (db) => db.update(
                _table,
                {...values, if (reschedule) 'reminded': 0},
                where: 'id = ? AND owner_uid = ?',
                whereArgs: [payment.id, owner],
              ),
          expectedOwner: owner);
      if (reschedule) await _cancelNotice(payment.id);
    }
  }

  static Future<void> togglePaid(String owner, FuturePayment payment) async {
    await DB.writeBackupChange(
        (db) => db.update(
              _table,
              {'paid': payment.paid ? 0 : 1, if (payment.paid) 'reminded': 0},
              where: 'id = ? AND owner_uid = ?',
              whereArgs: [payment.id, owner],
            ),
        expectedOwner: owner);
    if (!payment.paid) await _cancelNotice(payment.id);
  }

  static Future<void> delete(String owner, FuturePayment payment) async {
    await DB.writeBackupChange(
        (db) => db.delete(
              _table,
              where: 'id = ? AND owner_uid = ?',
              whereArgs: [payment.id, owner],
            ),
        expectedOwner: owner);
    await _cancelNotice(payment.id);
  }

  static Future<bool> notificationsEnabled() async =>
      Platform.isAndroid && (await _invoke<bool>('enabled') ?? false);

  static Future<void> schedule(
      String owner, List<FuturePayment> payments) async {
    if (!Platform.isAndroid ||
        FirebaseAuth.instance.currentUser?.uid != owner) {
      return;
    }
    final now = DateTime.now();
    final today = FuturePayment.dayKey(now);
    await _invoke<void>('schedule', {
      'owner': owner,
      'payments': [
        for (final payment in payments)
          if (!payment.paid &&
              !payment.reminded &&
              FuturePayment.dayKey(payment.dueDate) >= today)
            {
              'id': payment.id,
              'day': FuturePayment.dayKey(payment.dueDate),
              'at': DateTime(payment.dueDate.year, payment.dueDate.month,
                      payment.dueDate.day - 3, 9)
                  .millisecondsSinceEpoch,
            },
      ],
    });
  }

  static Future<void> signOut() async {
    if (Platform.isAndroid) await _invoke<void>('clear');
  }

  static Future<void> _cancelNotice(int id) async {
    if (Platform.isAndroid) await _invoke<void>('cancel', id);
  }

  static Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      // The bill remains saved. The next screen load can retry scheduling.
      debugPrint('Payment reminder request failed: ${error.code}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
