import 'dart:async';
import 'dart:math';

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import 'accounts.dart';
import 'local_sync.dart';
import 'supabase_backup.dart';
import 'widget_sync.dart';

typedef Rec = Map<String, Object?>;

enum PdfTxnStatus { added, mergedSelf, linked, duplicate }

/// Local SQLite storage. Everything stays on the phone (free, offline).
class DB {
  static const _backupQueue = 'supabase_backup_queue';
  static const _accountTables = {
    'txns':
        'ref, amount, type, party, remark, date, account_key, finance_account_id, transfer_account_id',
    'finance_accounts':
        'id, name, kind, opening_paise, icon, color, created_ms, updated_ms, archived',
    'payee_map': 'party, remark',
    'bank_balances': 'account_key, month, bank_name, opening, closing',
  };
  static Database? _db;
  static Future<Database>? _opening;

  static Future<Database> get db async {
    if (_db != null && _db!.isOpen) return _db!;
    try {
      _db = await (_opening ??= _open());
      return _db!;
    } finally {
      _opening = null;
    }
  }

  static Future<Database> _open() async {
    final path = join(await getDatabasesPath(), 'spend.db');
    return openDatabase(
      path,
      version: 11,
      onCreate: (d, _) async {
        await d.execute('''CREATE TABLE IF NOT EXISTS txns(
          ref TEXT PRIMARY KEY,
          amount REAL NOT NULL,
          type TEXT NOT NULL,
          party TEXT NOT NULL,
          remark TEXT,
          date INTEGER NOT NULL,
          account_key TEXT,
          finance_account_id TEXT,
          transfer_account_id TEXT)''');
        await d.execute(
            'CREATE TABLE payee_map(party TEXT PRIMARY KEY, remark TEXT NOT NULL)');
        await d.execute('''CREATE TABLE bank_balances(
          account_key TEXT NOT NULL,
          month INTEGER NOT NULL,
          bank_name TEXT NOT NULL,
          opening REAL NOT NULL,
          closing REAL NOT NULL,
          PRIMARY KEY (account_key, month))''');
        await _createFuturePayments(d);
        await _createBackupQueue(d);
        await _createFinanceStorage(d, existing: false);
        await _createAccountStorage(d);
        await LocalSync.create(d);
      },
      onUpgrade: (d, oldVersion, _) async {
        if (oldVersion < 2) {
          await d.execute('''CREATE TABLE IF NOT EXISTS bank_balances(
            account_key TEXT NOT NULL,
            month INTEGER NOT NULL,
            bank_name TEXT NOT NULL,
            opening REAL NOT NULL,
            closing REAL NOT NULL,
            PRIMARY KEY (account_key, month))''');
        }
        if (oldVersion < 3) {
          final cols = await d.rawQuery('PRAGMA table_info(txns)');
          final hasAccountKey = cols.any((c) => c['name'] == 'account_key');
          if (!hasAccountKey) {
            await d.execute('ALTER TABLE txns ADD COLUMN account_key TEXT');
          }
        }
        if (oldVersion < 4) await _createFuturePayments(d);
        if (oldVersion < 5) await _createBackupQueue(d);
        if (oldVersion < 7) await _createAccountStorage(d, legacy: true);
        if (oldVersion >= 4 && oldVersion < 8) {
          await d.execute(
              'ALTER TABLE future_payments ADD COLUMN backup_client_id TEXT');
        }
        if (oldVersion >= 5 && oldVersion < 8) {
          await d.execute(
              'ALTER TABLE $_backupQueue ADD COLUMN baseline_checked INTEGER NOT NULL DEFAULT 0');
        }
        if (oldVersion < 11) await _createFinanceStorage(d, existing: true);
        if (oldVersion < 9) {
          await LocalSync.create(d, inheritInstallation: true);
        } else if (oldVersion < 10) {
          await LocalSync.addLegacyScanVersion(d);
        }
        if (oldVersion >= 9 && oldVersion < 11) {
          await LocalSync.captureTable(d, 'finance_accounts');
        }
      },
    );
  }

  static Future<void> _createFuturePayments(Database d) => d.execute('''
    CREATE TABLE future_payments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      owner_uid TEXT NOT NULL,
      name TEXT NOT NULL,
      amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
      due_day INTEGER NOT NULL,
      paid INTEGER NOT NULL DEFAULT 0,
      reminded INTEGER NOT NULL DEFAULT 0,
      backup_client_id TEXT
    )
  ''');

  static Future<void> _createBackupQueue(Database d) => d.execute('''
    CREATE TABLE $_backupQueue (
      owner_uid TEXT PRIMARY KEY,
      generation INTEGER NOT NULL,
      pending INTEGER NOT NULL,
      baseline_checked INTEGER NOT NULL DEFAULT 0
    )
  ''');

  static Future<void> _createFinanceStorage(Database d,
      {required bool existing}) async {
    if (existing) {
      for (final table in ['txns', 'txns_by_owner']) {
        final columns = await d.rawQuery('PRAGMA table_info($table)');
        for (final name in ['finance_account_id', 'transfer_account_id']) {
          if (!columns.any((column) => column['name'] == name)) {
            await d.execute('ALTER TABLE $table ADD COLUMN $name TEXT');
          }
        }
      }
    }
    await d.execute('''
      CREATE TABLE IF NOT EXISTS finance_accounts (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        kind TEXT NOT NULL,
        opening_paise INTEGER NOT NULL,
        icon INTEGER NOT NULL,
        color INTEGER NOT NULL,
        created_ms INTEGER NOT NULL,
        updated_ms INTEGER NOT NULL,
        archived INTEGER NOT NULL DEFAULT 0
      )
    ''');
    if (existing) {
      await d.execute('''CREATE TABLE IF NOT EXISTS finance_accounts_by_owner AS
        SELECT CAST('' AS TEXT) AS owner_uid, finance_accounts.* FROM finance_accounts WHERE 0''');
      await d.execute(
          'CREATE INDEX IF NOT EXISTS finance_accounts_owner ON finance_accounts_by_owner(owner_uid)');
    }
    await d.execute(
        'CREATE INDEX IF NOT EXISTS txns_date_ref ON txns(date DESC, ref DESC)');
    await d.execute(
        'CREATE INDEX IF NOT EXISTS txns_finance_account ON txns(finance_account_id)');
    await d.execute(
        'CREATE INDEX IF NOT EXISTS txns_transfer_account ON txns(transfer_account_id)');
  }

  static Future<void> _createAccountStorage(Database d,
      {bool legacy = false}) async {
    await d.execute('''CREATE TABLE local_account (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      owner_uid TEXT NOT NULL
    )''');
    for (final table in _accountTables.keys) {
      if (legacy && table == 'finance_accounts') continue;
      await d.execute('''CREATE TABLE ${table}_by_owner AS
        SELECT CAST('' AS TEXT) AS owner_uid, $table.* FROM $table WHERE 0''');
      await d.execute(
          'CREATE INDEX ${table}_owner ON ${table}_by_owner(owner_uid)');
    }
  }

  static Future<String?> activeOwner(DatabaseExecutor db) async {
    final rows = await db.query('local_account', columns: ['owner_uid']);
    return rows.isEmpty ? null : rows.single['owner_uid'] as String;
  }

  /// Park the previous account's entries on this device. Native widgets keep
  /// using the active tables, and reminders keep their existing owner-scoped IDs.
  static Future<void> activateAccount(String? owner,
      {bool restoredSession = false}) async {
    final next = owner ?? '';
    await (await db).transaction((txn) async {
      final previous = await activeOwner(txn);
      if (previous == next) return;
      await LocalSync.pause(txn, true);
      final adoptLegacyCache = previous == null && restoredSession;
      if (next.isNotEmpty &&
          (previous == '' || (previous == null && !adoptLegacyCache))) {
        // A later sign-in does not identify the owner of a signed-out cache.
        for (final entry in _accountTables.entries) {
          final table = entry.key;
          final columns = entry.value;
          await txn
              .rawInsert('''INSERT INTO ${table}_by_owner (owner_uid, $columns)
            SELECT '', $columns FROM $table''');
          await txn.delete(table);
        }
      }
      if (previous != null) {
        for (final entry in _accountTables.entries) {
          final table = entry.key;
          final columns = entry.value;
          final archive = '${table}_by_owner';
          if (previous.isNotEmpty) {
            await txn.rawInsert('''INSERT INTO $archive (owner_uid, $columns)
              SELECT ?, $columns FROM $table''', [previous]);
            await txn.delete(table);
          }
          await txn.rawInsert('''INSERT OR IGNORE INTO $table ($columns)
              SELECT $columns FROM $archive WHERE owner_uid = ?''', [next]);
          await txn.delete(archive, where: 'owner_uid = ?', whereArgs: [next]);
        }
      }
      // Only the original restored session can adopt a pre-ownership cache.
      await txn.insert('local_account', {'id': 1, 'owner_uid': next},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await LocalSync.pause(txn, false);
    });
  }

  /// SQLite triggers commit pending sync records with their local changes.
  static Future<int> writeBackupChange(
    Future<int> Function(DatabaseExecutor) write, {
    String? expectedOwner,
    bool atomic = false,
  }) async {
    final owner = SupabaseBackup.currentOwner;
    final database = await db;
    final queueBackup =
        owner != null && (expectedOwner == null || owner == expectedOwner);
    if (!atomic && !queueBackup && expectedOwner == null) {
      return write(database);
    }
    final changed = await database.transaction((txn) async {
      final requiredOwner = expectedOwner ?? owner;
      if (requiredOwner != null && await activeOwner(txn) != requiredOwner) {
        throw StateError('The local account changed before saving.');
      }
      return write(txn);
    });
    if (changed > 0 && queueBackup) SupabaseBackup.schedulePending();
    return changed;
  }

  /// Merge active cloud rows while keeping entries already on the phone.
  static Future<int> mergeBackup(
    String owner,
    Map<String, List<Rec>> cloud,
    String Function(int) paymentClientId,
  ) async {
    return (await db).transaction((txn) async {
      if (await activeOwner(txn) != owner ||
          SupabaseBackup.currentOwner != owner) {
        throw StateError('The local account changed before restoring.');
      }
      final payments = await txn.query('future_payments',
          columns: ['id', 'backup_client_id'],
          where: 'owner_uid = ?',
          whereArgs: [owner]);
      final paymentIds = {
        for (final row in payments)
          row['backup_client_id'] as String? ??
              paymentClientId(row['id'] as int),
      };
      final deletedPayments = await txn.query(LocalSync.outbox,
          columns: ['row_key', 'cloud_id'],
          where:
              "owner_uid = ? AND table_name = 'future_payments' AND deleted = 1",
          whereArgs: [owner]);
      final deletedPaymentIds = {
        for (final row in deletedPayments)
          row['cloud_id'] ??
              paymentClientId(int.parse(row['row_key'] as String)),
      };
      final batch = txn.batch();
      await LocalSync.pause(txn, true);
      final pending = await txn.query(LocalSync.outbox,
          columns: ['table_name', 'row_key', 'key_part', 'seed', 'deleted'],
          where: 'owner_uid = ?',
          whereArgs: [owner]);
      final explicit = {
        for (final row in pending)
          if (row['seed'] == 0) (row['table_name'], row['row_key']),
      };
      final deletions = {
        for (final row in pending)
          if (row['deleted'] == 1)
            (row['table_name'], row['row_key'], row['key_part']),
      };
      for (final table in _accountTables.keys) {
        final remoteRows = cloud[table];
        if (remoteRows == null || remoteRows.isEmpty) continue;
        final key = switch (table) {
          'txns' => 'ref',
          'finance_accounts' => 'id',
          'payee_map' => 'party',
          _ => 'account_key',
        };
        final reconcile =
            cloud.containsKey('finance_accounts') && table != 'bank_balances';
        final local = <Object?, Rec>{
          if (reconcile)
            for (final row in await txn.query(table)) row[key]: row,
        };
        for (final remote in remoteRows) {
          final row = Rec.from(remote);
          final deleted = row.remove('deleted_at') != null;
          final id = row[key] as String;
          if (reconcile) {
            if (explicit.contains((table, id))) continue;
            if (deleted) {
              batch.delete(LocalSync.outbox,
                  where:
                      'owner_uid = ? AND table_name = ? AND row_key = ? AND seed = 1',
                  whereArgs: [owner, table, id]);
              batch.delete(table, where: '$key = ?', whereArgs: [id]);
            } else {
              final old = local[id];
              if (old != null &&
                  row.entries.every((field) => old[field.key] == field.value)) {
                continue;
              }
              batch.insert(table, row,
                  conflictAlgorithm: ConflictAlgorithm.replace);
            }
          } else {
            final part =
                table == 'bank_balances' ? row['month'].toString() : '';
            if (deletions.contains((table, id, part))) continue;
            batch.insert(table, row,
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }
          batch.rawQuery('SELECT changes() AS count');
        }
      }
      for (final row in cloud['future_payments']!) {
        final clientId = row['client_id'] as String;
        if (!paymentIds.add(clientId) || deletedPaymentIds.contains(clientId)) {
          continue;
        }
        batch.insert('future_payments', {
          'owner_uid': owner,
          'name': row['name'],
          'amount_paise': row['amount_paise'],
          'due_day': row['due_day'],
          'paid': row['paid'] == true ? 1 : 0,
          'reminded': row['reminded'] == true ? 1 : 0,
          'backup_client_id': clientId,
        });
        batch.rawQuery('SELECT changes() AS count');
      }
      final results = await batch.commit();
      if (SupabaseBackup.currentOwner != owner) {
        throw StateError('The local account changed before restoring.');
      }
      await LocalSync.pause(txn, false);
      return results
          .whereType<List<Map<String, Object?>>>()
          .fold<int>(0, (total, rows) => total + (rows.single['count'] as int));
    });
  }

  static String _norm(String s) => s.trim().toLowerCase();

  /// Insert a parsed transaction. Duplicate UPI refs are ignored.
  /// If the payee already has a remark saved, it is applied automatically.
  /// Returns true if a new row was inserted.
  static Future<bool> insert(Rec t, {bool updateWidget = true}) async {
    final row = Rec.from(t);
    final id = await writeBackupChange((db) async {
      await _applyPayeeRemark(db, row);
      return db.insert('txns', row,
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }, atomic: true);
    if (id != 0 && updateWidget) {
      unawaited(updateHomeWidget());
    }
    return id != 0;
  }

  /// Insert a parsed transaction from a bank PDF.
  /// If the same UPI ref already exists with the opposite type (debit vs credit)
  /// from another bank account, merges both into a single `'self'` transfer row.
  static Future<PdfTxnStatus> insertFromPdf(Rec t,
      {required String bankLabel, String? expectedOwner}) async {
    var status = PdfTxnStatus.duplicate;
    await writeBackupChange((db) async {
      final row = Rec.from(t);
      final ref = row['ref'] as String;
      final assigned = row['finance_account_id'] as String?;
      if (assigned != null) await FinanceAccounts.requireAccount(db, assigned);
      final old = (await db.query('txns', where: 'ref = ?', whereArgs: [ref]))
          .firstOrNull;
      if (old == null) {
        await _applyPayeeRemark(db, row);
        await db.insert('txns', row);
        status = PdfTxnStatus.added;
        return 1;
      }
      final oldType = old['type'];
      final newType = row['type'];
      final oldAccount = old['finance_account_id'] as String?;
      if (oldType != newType &&
          oldType != 'self' &&
          newType != 'self' &&
          (oldAccount == null || oldAccount != assigned)) {
        final source = newType == 'credit' ? oldAccount : assigned;
        final destination = newType == 'credit' ? assigned : oldAccount;
        final label = newType == 'credit'
            ? '${old['party']} → $bankLabel'
            : '$bankLabel → ${old['party']}';
        status = PdfTxnStatus.mergedSelf;
        return db.update(
            'txns',
            {
              'type': 'self',
              'party': label,
              'remark': 'self transfer',
              'finance_account_id': source,
              'transfer_account_id': destination,
            },
            where: 'ref = ?',
            whereArgs: [ref]);
      }
      final key = row['account_key'];
      final linkStatement = old['account_key'] == null && key != null;
      final linkAccount = assigned != null &&
          oldType == newType &&
          oldType != 'self' &&
          oldAccount == null;
      if (linkStatement || linkAccount) {
        status = PdfTxnStatus.linked;
        return db.update(
            'txns',
            {
              if (linkStatement) 'account_key': key,
              if (linkAccount) 'finance_account_id': assigned,
            },
            where: 'ref = ?',
            whereArgs: [ref]);
      }
      return 0;
    }, expectedOwner: expectedOwner, atomic: true);
    if (status == PdfTxnStatus.added || status == PdfTxnStatus.mergedSelf) {
      unawaited(updateHomeWidget());
    }
    return status;
  }

  static Future<void> saveBankBalance({
    required String accountKey,
    required int month,
    required String bankName,
    required double opening,
    required double closing,
    String? expectedOwner,
  }) async {
    final row = <String, Object?>{
      'account_key': accountKey,
      'month': month,
      'bank_name': bankName,
      'opening': opening,
      'closing': closing,
    };
    await writeBackupChange(
        (db) => db.insert(
              'bank_balances',
              row,
              conflictAlgorithm: ConflictAlgorithm.replace,
            ),
        expectedOwner: expectedOwner);
  }

  static Future<List<Rec>> bankBalances(int month) async => (await db).query(
        'bank_balances',
        where: 'month=?',
        whereArgs: [month],
        orderBy: 'bank_name ASC',
      );

  static Future<List<Rec>> byAccount(
      String accountKey, int from, int to) async {
    final d = await db;
    final banks =
        await d.query('bank_balances', where: 'month=?', whereArgs: [from]);
    if (banks.length <= 1) {
      return d.rawQuery(
        "SELECT * FROM txns WHERE (account_key=? OR (account_key IS NULL AND party != 'cash')) AND date>=? AND date<? ORDER BY date DESC",
        [accountKey, from, to],
      );
    }
    return d.rawQuery(
      'SELECT * FROM txns WHERE account_key=? AND date>=? AND date<? ORDER BY date DESC',
      [accountKey, from, to],
    );
  }

  /// Entry typed by hand (cash or online).
  static Future<void> addManual(
    double amount,
    String type,
    String remark, {
    String party = 'cash',
    DateTime? date,
    String? financeAccountId,
  }) async {
    if (!amount.isFinite ||
        amount <= 0 ||
        !['debit', 'credit'].contains(type)) {
      throw ArgumentError('Invalid transaction');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final row = <String, Object?>{
      'ref': newReference('manual'),
      if (financeAccountId != null) 'finance_account_id': financeAccountId,
      'amount': amount,
      'type': type,
      'party': party,
      'remark': _norm(remark),
      'date': date?.millisecondsSinceEpoch ?? now,
    };
    await writeBackupChange((db) async {
      if (financeAccountId != null) {
        await FinanceAccounts.requireAccount(db, financeAccountId);
      }
      return db.insert('txns', row);
    }, atomic: true);
    unawaited(updateHomeWidget());
  }

  static Future<void> _applyPayeeRemark(DatabaseExecutor db, Rec row) async {
    if (row['remark'] != null) return;
    final mappings = await db.query('payee_map',
        where: 'party = ?', whereArgs: [row['party']], limit: 1);
    if (mappings.isNotEmpty) row['remark'] = mappings.single['remark'];
  }

  static String newReference(String prefix) {
    final random = Random.secure();
    final suffix = List.generate(
            3, (_) => random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'))
        .join();
    return '$prefix-${DateTime.now().millisecondsSinceEpoch}-$suffix';
  }

  static Future<void> editTransaction(
    String ref, {
    required double amount,
    required String type,
    required String party,
    required String remark,
    required DateTime date,
    String? financeAccountId,
  }) async {
    if (!amount.isFinite ||
        amount <= 0 ||
        !['debit', 'credit'].contains(type)) {
      throw ArgumentError('Invalid transaction');
    }
    await writeBackupChange((db) async {
      final current = await db
          .query('txns', where: "ref = ? AND type <> 'self'", whereArgs: [ref]);
      if (current.isEmpty) throw StateError('The transaction is unavailable');
      if (financeAccountId != null) {
        await FinanceAccounts.requireAccount(db, financeAccountId,
            allowArchived:
                current.single['finance_account_id'] == financeAccountId);
      }
      return db.update(
          'txns',
          {
            'amount': amount,
            'type': type,
            'party': party,
            'remark': remark.trim().isEmpty ? null : _norm(remark),
            'date': date.millisecondsSinceEpoch,
            'finance_account_id': financeAccountId,
          },
          where: 'ref = ?',
          whereArgs: [ref]);
    }, atomic: true);
    unawaited(updateHomeWidget());
  }

  static Future<List<String>> categories() async {
    final rows = await (await db).rawQuery('''
      SELECT remark FROM txns WHERE type <> 'self' AND LENGTH(TRIM(remark)) > 0
      UNION SELECT remark FROM payee_map WHERE LENGTH(TRIM(remark)) > 0
      ORDER BY remark
    ''');
    return rows.map((row) => row['remark'] as String).toList();
  }

  static Future<void> renameCategory(String old, String replacement) async {
    final name = _norm(replacement);
    if (name.isEmpty || old == name) return;
    await writeBackupChange((db) async {
      final entries = await db.update('txns', {'remark': name},
          where: "remark = ? AND type <> 'self'", whereArgs: [old]);
      final payees = await db.update('payee_map', {'remark': name},
          where: 'remark = ?', whereArgs: [old]);
      return entries + payees;
    }, atomic: true);
    unawaited(updateHomeWidget());
  }

  static Future<void> deleteEntries(Iterable<String> refs) async {
    final selected = refs.toSet();
    if (selected.isEmpty) return;
    await writeBackupChange((db) async {
      var deleted = 0;
      for (final ref in selected) {
        deleted += await db.delete('txns', where: 'ref = ?', whereArgs: [ref]);
      }
      return deleted;
    }, atomic: true);
    unawaited(updateHomeWidget());
  }

  /// Save a remark once for a payee; applies to all past + future payments.
  static Future<void> setRemark(String party, String remark) async {
    final r = _norm(remark);
    await writeBackupChange((db) async {
      final id = await db.insert('payee_map', {'party': party, 'remark': r},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await db.update('txns', {'remark': r},
          where: 'party=?', whereArgs: [party]);
      return id;
    }, atomic: true);
    unawaited(updateHomeWidget());
  }

  static Future<Map<String, double>> totals(int from, int to) async {
    final rows = await (await db).rawQuery(
        'SELECT type, SUM(amount) s FROM txns WHERE date>=? AND date<? GROUP BY type',
        [from, to]);
    final m = <String, double>{'debit': 0, 'credit': 0};
    for (final r in rows) {
      m[r['type'] as String] = (r['s'] as num).toDouble();
    }
    return m;
  }

  /// Spending grouped by remark (tea, petrol, ...).
  static Future<List<Rec>> spendByRemark(int from, int to) async =>
      (await db).rawQuery('''SELECT remark, COUNT(*) cnt, SUM(amount) total
        FROM txns
        WHERE type='debit' AND remark IS NOT NULL AND date>=? AND date<?
        GROUP BY remark ORDER BY total DESC''', [from, to]);

  /// Different stores/payees inside one remark.
  static Future<List<Rec>> storesInRemark(
          String remark, int from, int to) async =>
      (await db).rawQuery('''SELECT party, COUNT(*) cnt, SUM(amount) total
        FROM txns
        WHERE type='debit' AND remark=? AND date>=? AND date<?
        GROUP BY party ORDER BY total DESC''', [remark, from, to]);

  /// Money received, grouped by remark/name (mom, dad, split...) or payee id.
  static Future<List<Rec>> received(int from, int to) async =>
      (await db).rawQuery('''SELECT COALESCE(remark, party) name,
          COUNT(*) cnt, SUM(amount) total, GROUP_CONCAT(DISTINCT party) parties
        FROM txns
        WHERE type='credit' AND date>=? AND date<?
        GROUP BY name ORDER BY total DESC''', [from, to]);

  /// Payees that still need a remark, split by paid (debit) and received (credit).
  static Future<List<Rec>> untagged(int from, int to) async =>
      (await db).rawQuery('''SELECT party, COUNT(*) cnt,
          SUM(CASE WHEN type='debit' THEN amount ELSE 0 END) debit,
          SUM(CASE WHEN type='credit' THEN amount ELSE 0 END) credit
        FROM txns
        WHERE remark IS NULL AND date>=? AND date<?
        GROUP BY party, type ORDER BY (debit + credit) DESC''', [from, to]);

  static Future<List<Rec>> all(int from, int to) async => (await db).rawQuery(
      'SELECT * FROM txns WHERE date>=? AND date<? ORDER BY date DESC, ref DESC',
      [from, to]);
}
