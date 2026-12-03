import 'package:flutter_test/flutter_test.dart';
import 'package:spend_tracker/pdf_importer.dart';

void main() {
  test('parses YES Bank statement rows with UPI notes and running balance', () {
    const sample = '''
Statement of account
A/C Opening Date:
29-09-2026
Transaction Date
Value Date
Cheque No/ Reference No
Description
Withdrawals
Deposits
Running
Balance
01-Nov-2026
01-Nov-2026
AXI3f9fcab3c91b409a898a542f29cc37e0OUT
UPI/ 667123914785/ From:keyurmistry334-4@okaxis/
To:paytm.s3fuy9a@pty/ nasto
200.00
15,239.89
01-Nov-2026
01-Nov-2026
AXIaa901ced6c7143bb92eb9bd2069fc41aINW
UPI/ 261385163056/ From:goog-payments@axisbank/
To:keyurmistry334-4@oksbi/ UPI
1.00
15,240.89
05-Nov-2026
05-Nov-2026
HDF99c131cdb3fb42ae917208a285f2fe31INW
UPI/ 132378948624/ From:patelakshu46-4@okhdfcbank/
To:keyurmistry334-4@oksbi/ October salary
10,630.00
25,893.89
''';

    final txns = parseStatementText(sample);
    expect(txns.length, 3);

    expect(txns[0]['ref'], '667123914785');
    expect(txns[0]['type'], 'debit');
    expect(txns[0]['amount'], 200.0);
    expect(txns[0]['party'], 'paytm.s3fuy9a@pty');
    expect(txns[0]['remark'], 'nasto');

    expect(txns[1]['ref'], '261385163056');
    expect(txns[1]['type'], 'credit');
    expect(txns[1]['amount'], 1.0);
    expect(txns[1]['party'], 'goog-payments@axisbank');
    expect(txns[1]['remark'], isNull);

    expect(txns[2]['ref'], '132378948624');
    expect(txns[2]['type'], 'credit');
    expect(txns[2]['amount'], 10630.0);
    expect(txns[2]['party'], 'patelakshu46-4@okhdfcbank');
    expect(txns[2]['remark'], 'october salary');
  });
}
