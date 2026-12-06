import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:spend_tracker/accounts.dart';
import 'package:spend_tracker/db.dart';
import 'package:spend_tracker/local_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _owner = 'finance-a';
const _device = '6188a43c-3aee-409f-8ae9-870957d3bd96';

Future<FinanceAccount> _create(
    String name, FinanceAccountType type, int opening) async {
  await FinanceAccounts.save(
      name: name,
      type: type,
      openingPaise: opening,
      icon: type.index,
      color: 0);
  return (await FinanceAccounts.list())
      .firstWhere((account) => account.name == name);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('spend-tracker-accounts-');
    await databaseFactory.setDatabasesPath(directory.path);
    await DB.activateAccount(_owner, restoredSession: true);
    await LocalSync.initialize(_owner, _device);
  });

  tearDown(() async {
    await (await DB.db).close();
    await databaseFactory.deleteDatabase(path.join(directory.path, 'spend.db'));
    await directory.delete();
  });

  test('credit card repayments move value without altering spending or income',
      () async {
    final bank = await _create('Bank', FinanceAccountType.bank, 200000);
    final card = await _create('Card', FinanceAccountType.creditCard, -10000);
    await DB.addManual(340.25, 'debit', 'Groceries',
        party: 'online', financeAccountId: card.id);
    await FinanceAccounts.transfer(
        source: bank.id,
        destination: card.id,
        amountPaise: 15000,
        date: DateTime.now());
    final accounts = {
      for (final account in await FinanceAccounts.list()) account.id: account
    };
    expect(accounts[bank.id]!.balancePaise, 185000);
    expect(accounts[card.id]!.outstandingPaise, 29025);
    expect(await DB.totals(0, DateTime.now().millisecondsSinceEpoch + 1000),
        containsPair('debit', 340.25));
    expect(
        (await DB.totals(
            0, DateTime.now().millisecondsSinceEpoch + 1000))['credit'],
        0);
    expect((await FinanceAccounts.history(bank.id)).single['type'], 'self');
    expect(await FinanceAccounts.history(card.id), hasLength(2));
    await FinanceAccounts.setArchived(card, true);
    expect((await FinanceAccounts.list()).last.archived, isTrue);
    expect(await FinanceAccounts.history(card.id), hasLength(2));
  });

  test(
      'account records and links survive sign-out, retry, and an older cloud schema',
      () async {
    final cash = await _create('Wallet', FinanceAccountType.cash, 10000);
    await DB.addManual(10, 'debit', 'Coffee', financeAccountId: cash.id);
    await DB.addManual(8, 'credit', 'Legacy entry');
    final legacy = (await LocalSync.prepare(_owner, _device, (_) => 'unused',
        financeSupported: false))!;
    final legacyRow = (legacy.changes.single as Map)['row'] as Map;
    expect(legacyRow['remark'], 'legacy entry');
    expect(legacyRow.containsKey('finance_account_id'), isFalse);
    await LocalSync.acknowledge(_owner, _device, legacy.revision, legacy.ids);
    expect(
        await LocalSync.prepare(_owner, _device, (_) => 'unused',
            financeSupported: false),
        isNull);

    final queued = (await LocalSync.prepare(_owner, _device, (_) => 'unused'))!;
    expect(queued.changes.map((c) => (c as Map)['table']),
        ['finance_accounts', 'txns']);
    expect(((queued.changes.last as Map)['row'] as Map)['finance_account_id'],
        cash.id);
    await DB.activateAccount('finance-b');
    expect(await FinanceAccounts.list(), isEmpty);
    expect(
        await DB.all(0, DateTime.now().millisecondsSinceEpoch + 1000), isEmpty);
    await DB.activateAccount(_owner);
    expect((await FinanceAccounts.list()).single.balancePaise, 9000);
    final replay = (await LocalSync.prepare(_owner, _device, (_) => 'unused'))!;
    expect(replay.revision, queued.revision);
    expect(replay.ids, queued.ids);
    expect(replay.changes, queued.changes);
  });

  test(
      'statement imports link once and match both bank sides into one transfer',
      () async {
    final source = await _create('Bank', FinanceAccountType.bank, 50000);
    final destination = await _create('Wallet', FinanceAccountType.wallet, 0);
    final record = <String, Object?>{
      'ref': 'statement-reference',
      'amount': 125.5,
      'type': 'debit',
      'date': DateTime.now().millisecondsSinceEpoch,
      'party': 'Test payee',
      'account_key': 'bank-statement',
    };
    expect(
        await DB.insertFromPdf(record, bankLabel: 'Bank'), PdfTxnStatus.added);
    final debit = {...record, 'finance_account_id': source.id};
    expect(
        await DB.insertFromPdf(debit, bankLabel: 'Bank'), PdfTxnStatus.linked);
    expect(await DB.insertFromPdf(debit, bankLabel: 'Bank'),
        PdfTxnStatus.duplicate);
    final credit = {
      ...record,
      'type': 'credit',
      'account_key': 'wallet-statement',
      'finance_account_id': destination.id,
    };
    expect(await DB.insertFromPdf(credit, bankLabel: 'Wallet'),
        PdfTxnStatus.mergedSelf);
    expect(await DB.insertFromPdf(credit, bankLabel: 'Wallet'),
        PdfTxnStatus.duplicate);
    final accounts = {
      for (final account in await FinanceAccounts.list()) account.id: account
    };
    expect(accounts[source.id]!.balancePaise, 37450);
    expect(accounts[destination.id]!.balancePaise, 12550);
    final totals =
        await DB.totals(0, DateTime.now().millisecondsSinceEpoch + 1000);
    expect((totals['debit'], totals['credit']), (0, 0));
  });
}
