import 'package:sqflite/sqflite.dart';

import 'db.dart';
import 'widget_sync.dart';

enum FinanceAccountType {
  cash('Cash'),
  bank('Bank account'),
  creditCard('Credit card'),
  wallet('Digital wallet'),
  custom('Custom');

  const FinanceAccountType(this.label);
  final String label;
}

const legacyCash = '@cash';
const legacyOnline = '@online';

String legacyAccountLabel(String key) =>
    key == legacyCash ? 'Cash (unassigned)' : 'Online (unassigned)';

bool matchesAccount(Rec row, String account) {
  final source = row['finance_account_id'];
  final destination = row['transfer_account_id'];
  if (account == legacyCash || account == legacyOnline) {
    return source == null &&
        destination == null &&
        (row['party'] == 'cash') == (account == legacyCash);
  }
  return source == account || destination == account;
}

class FinanceAccount {
  const FinanceAccount({
    required this.id,
    required this.name,
    required this.type,
    required this.openingPaise,
    required this.balancePaise,
    required this.icon,
    required this.color,
    required this.created,
    required this.updated,
    required this.archived,
  });

  factory FinanceAccount.fromRow(Rec row) => FinanceAccount(
        id: row['id'] as String,
        name: row['name'] as String,
        type: FinanceAccountType.values.byName(row['kind'] as String),
        openingPaise: row['opening_paise'] as int,
        balancePaise: (row['balance_paise'] as num).toInt(),
        icon: row['icon'] as int,
        color: row['color'] as int,
        created: DateTime.fromMillisecondsSinceEpoch(row['created_ms'] as int),
        updated: DateTime.fromMillisecondsSinceEpoch(row['updated_ms'] as int),
        archived: row['archived'] == 1,
      );

  final String id;
  final String name;
  final FinanceAccountType type;
  final int openingPaise;
  final int balancePaise;
  final int icon;
  final int color;
  final DateTime created;
  final DateTime updated;
  final bool archived;

  bool get isCreditCard => type == FinanceAccountType.creditCard;
  int get outstandingPaise =>
      isCreditCard && balancePaise < 0 ? -balancePaise : 0;
}

class FinanceAccounts {
  static Future<List<FinanceAccount>> list() async {
    final rows = await (await DB.db).rawQuery('''
      SELECT a.*, a.opening_paise + COALESCE(movement.delta, 0) AS balance_paise
      FROM finance_accounts a
      LEFT JOIN (
        SELECT account_id, SUM(delta) AS delta FROM (
          SELECT finance_account_id AS account_id,
            CASE WHEN type = 'credit' THEN CAST(ROUND(amount * 100) AS INTEGER)
              ELSE -CAST(ROUND(amount * 100) AS INTEGER) END AS delta
          FROM txns WHERE finance_account_id IS NOT NULL AND type IN ('debit', 'credit', 'self')
          UNION ALL
          SELECT transfer_account_id, CAST(ROUND(amount * 100) AS INTEGER)
          FROM txns WHERE transfer_account_id IS NOT NULL AND type = 'self'
        ) GROUP BY account_id
      ) movement ON movement.account_id = a.id
      ORDER BY a.archived, a.name COLLATE NOCASE, a.id
    ''');
    return rows.map(FinanceAccount.fromRow).toList();
  }

  static Future<List<Rec>> history(String account) async => (await DB.db).query(
        'txns',
        where: 'finance_account_id = ? OR transfer_account_id = ?',
        whereArgs: [account, account],
        orderBy: 'date DESC, ref DESC',
      );

  static Future<void> save({
    FinanceAccount? existing,
    required String name,
    required FinanceAccountType type,
    required int openingPaise,
    required int icon,
    required int color,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 100 ||
        openingPaise.abs() > 999999999999) {
      throw ArgumentError('Invalid account details');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final row = <String, Object?>{
      'name': trimmed,
      'kind': type.name,
      'opening_paise': openingPaise,
      'icon': icon,
      'color': color,
      'updated_ms': now,
    };
    await DB.writeBackupChange((db) async {
      if (existing == null) {
        return db.insert('finance_accounts', {
          ...row,
          'id': DB.newReference('account'),
          'created_ms': now,
          'archived': 0,
        });
      }
      return db.update('finance_accounts', row,
          where: 'id = ?', whereArgs: [existing.id]);
    }, atomic: true);
  }

  static Future<void> setArchived(FinanceAccount account, bool archived) async {
    await DB.writeBackupChange(
        (db) => db.update(
            'finance_accounts',
            {
              'archived': archived ? 1 : 0,
              'updated_ms': DateTime.now().millisecondsSinceEpoch,
            },
            where: 'id = ?',
            whereArgs: [account.id]),
        atomic: true);
  }

  static Future<Rec> requireAccount(DatabaseExecutor db, String id,
      {bool allowArchived = false}) async {
    final rows =
        await db.query('finance_accounts', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty || (!allowArchived && rows.single['archived'] == 1)) {
      throw StateError('This account is unavailable');
    }
    return rows.single;
  }

  static Future<void> transfer({
    String? reference,
    required String source,
    required String destination,
    required int amountPaise,
    required DateTime date,
  }) async {
    if (source == destination ||
        amountPaise <= 0 ||
        amountPaise > 999999999999) {
      throw ArgumentError('Choose two different accounts and a valid amount');
    }
    await DB.writeBackupChange((db) async {
      Rec? existing;
      if (reference != null) {
        final rows =
            await db.query('txns', where: 'ref = ?', whereArgs: [reference]);
        existing = rows.firstOrNull;
        if (existing == null) throw StateError('Transfer is unavailable');
      }
      final from = await requireAccount(db, source,
          allowArchived: existing?['finance_account_id'] == source);
      final to = await requireAccount(db, destination,
          allowArchived: existing?['transfer_account_id'] == destination);
      final row = <String, Object?>{
        'type': 'self',
        'party': '${from['name']} → ${to['name']}',
        'remark': 'transfer',
        'amount': amountPaise / 100,
        'date': date.millisecondsSinceEpoch,
        'finance_account_id': source,
        'transfer_account_id': destination,
      };
      if (reference == null) {
        return db.insert('txns', {...row, 'ref': DB.newReference('transfer')});
      }
      return db.update('txns', row, where: 'ref = ?', whereArgs: [reference]);
    }, atomic: true);
    await updateHomeWidget();
  }
}
