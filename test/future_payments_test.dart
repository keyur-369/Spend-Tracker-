import 'package:flutter_test/flutter_test.dart';
import 'package:spend_tracker/future_payments.dart';

void main() {
  FuturePayment bill(int day, int amountPaise, {bool paid = false}) {
    return FuturePayment.fromRow({
      'id': day,
      'name': 'Credit card',
      'amount_paise': amountPaise,
      'due_day': day,
      'paid': paid ? 1 : 0,
      'reminded': 0,
    });
  }

  test('next month includes only unpaid bills and handles year rollover', () {
    final payments = [
      bill(20261231, 30000),
      bill(20270101, 12025),
      bill(20270131, 24050),
      bill(20270115, 60000, paid: true),
      bill(20270201, 80000),
    ];

    expect(
      FuturePayment.nextMonthTotal(payments, DateTime(2026, 12, 30)),
      36075,
    );
  });
}
