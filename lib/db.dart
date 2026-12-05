import 'dart:async';

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import 'firebase_sync.dart';
import 'supabase_backup.dart';
import 'widget_sync.dart';

typedef Rec = Map<String, Object?>;

enum PdfTxnStatus { added, mergedSelf, linked, duplicate }

/// Local SQLite storage. Everything stays on the phone (free, offline).
class DB {
  static const _backupQueue = 'supabase_backup_queue';
  static const _deletedEntries = 'firestore_txn_deletions';
  static Database? _db;
  static Future<Database>? _opening;

  static Future<Database> get db async {
    if (_db != null && _db!.isOpen) return _db!;
    try {
      _db = await (_opening ??= _open());
      return _db!;
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  static Future<Database> _open() async {
    final path = join(await getDatabasesPath(), 'spend.db');
    return openDatabase(
      path,
      version: 6,
      onCreate: (d, _) async {
        await d.execute('''CREATE TABLE txns(
          ref TEXT PRIMARY KEY,
          amount REAL NOT NULL,
          type TEXT NOT NULL,
          party TEXT NOT NULL,
          remark TEXT,
          date INTEGER NOT NULL,
          account_key TEXT)''');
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
        await _createEntryDeletions(d);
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
        if (oldVersion < 6) await _createEntryDeletions(d);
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
      reminded INTEGER NOT NULL DEFAULT 0
    )
  ''');

  static Future<void> _createBackupQueue(Database d) => d.execute('''
    CREATE TABLE $_backupQueue (
      owner_uid TEXT PRIMARY KEY,
      generation INTEGER NOT NULL,
      pending INTEGER NOT NULL
    )
  ''');

  static Future<void> _createEntryDeletions(Database d) => d.execute('''
    CREATE TABLE $_deletedEntries (
      owner_uid TEXT NOT NULL,
      ref TEXT NOT NULL,
      pending INTEGER NOT NULL,
      PRIMARY KEY (owner_uid, ref)
    )
  ''');

  /// Commit the local change and its pending snapshot together.
  static Future<int> writeBackupChange(
    Future<int> Function(DatabaseExecutor) write, {
    String? expectedOwner,
    bool atomic = false,
  }) async {
    final owner = SupabaseBackup.currentOwner;
    final database = await db;
    final queueBackup =
        owner != null && (expectedOwner == null || owner == expectedOwner);
    if (!atomic && !queueBackup) return write(database);
    final changed = await database.transaction((txn) async {
      final count = await write(txn);
      if (count > 0 && queueBackup) {
        final updated = await txn.rawUpdate(
          'UPDATE $_backupQueue SET generation = generation + 1, pending = 1 WHERE owner_uid = ?',
          [owner],
        );
        if (updated == 0) {
          await txn.insert(
            _backupQueue,
            {'owner_uid': owner, 'generation': 1, 'pending': 1},
          );
        }
      }
      return count;
    });
    if (changed > 0 && queueBackup) SupabaseBackup.schedulePending();
    return changed;
  }

  static Future<int?> pendingBackup(DatabaseExecutor db, String owner) async {
    final rows = await db.query(_backupQueue,
        columns: ['generation'],
        where: 'owner_uid = ? AND pending = 1',
        whereArgs: [owner]);
    return rows.isEmpty ? null : rows.single['generation'] as int;
  }

  static Future<void> acknowledgeBackup(String owner, int generation) async {
    await (await db).update(_backupQueue, {'pending': 0},
        where: 'owner_uid = ? AND generation = ?',
        whereArgs: [owner, generation]);
  }

  static Future<void> clearSignedOutCache(String? owner) async {
    await (await db).transaction((txn) async {
      await txn.delete('txns');
      await txn.delete('payee_map');
      await txn.delete('bank_balances');
      if (owner != null) {
        await txn.update(_backupQueue, {'pending': 0},
            where: 'owner_uid = ?', whereArgs: [owner]);
      }
    });
  }

  static String _norm(String s) => s.trim().toLowerCase();

  /// Insert a parsed transaction. Duplicate UPI refs are ignored.
  /// If the payee already has a remark saved, it is applied automatically.
  /// Returns true if a new row was inserted.
  static Future<bool> insert(Rec t, {bool updateWidget = true}) async {
    final owner = CloudSync.uid;
    final d = await db;
    final row = Rec.from(t);
    if (row['remark'] == null) {
      final m = await d.query('payee_map',
          where: 'party=?', whereArgs: [row['party']], limit: 1);
      if (m.isNotEmpty) row['remark'] = m.first['remark'];
    }
    final id = await writeBackupChange((db) async {
      final id = await db.insert('txns', row,
          conflictAlgorithm: ConflictAlgorithm.ignore);
      if (id > 0 && owner != null) {
        await db.delete(_deletedEntries,
            where: 'owner_uid = ? AND ref = ?', whereArgs: [owner, row['ref']]);
      }
      return id;
    }, expectedOwner: owner, atomic: owner != null);
    if (id != 0) {
      unawaited(CloudSync.pushTxn(row));
      if (updateWidget) {
        unawaited(updateHomeWidget());
      }
    }
    return id != 0;
  }

  /// Insert a parsed transaction from a bank PDF.
  /// If the same UPI ref already exists with the opposite type (debit vs credit)
  /// from another bank account, merges both into a single `'self'` transfer row.
  static Future<PdfTxnStatus> insertFromPdf(Rec t,
      {required String bankLabel}) async {
    final d = await db;
    final ref = t['ref'] as String;
    final existing =
        await d.query('txns', where: 'ref=?', whereArgs: [ref], limit: 1);
    if (existing.isNotEmpty) {
      final oldType = existing.first['type'] as String;
      final newType = t['type'] as String;
      if (oldType != newType && oldType != 'self' && newType != 'self') {
        final oldParty = existing.first['party'] as String;
        final label = newType == 'credit'
            ? '$oldParty → $bankLabel'
            : '$bankLabel → $oldParty';
        await writeBackupChange((db) => db.update(
              'txns',
              {
                'type': 'self',
                'party': label,
                'remark': 'self transfer',
              },
              where: 'ref=?',
              whereArgs: [ref],
            ));
        final updated =
            await d.query('txns', where: 'ref=?', whereArgs: [ref], limit: 1);
        if (updated.isNotEmpty) {
          unawaited(CloudSync.pushTxn(updated.first));
        }
        unawaited(updateHomeWidget());
        return PdfTxnStatus.mergedSelf;
      }
      if (existing.first['account_key'] == null && t['account_key'] != null) {
        await writeBackupChange((db) => db.update(
              'txns',
              {'account_key': t['account_key']},
              where: 'ref=?',
              whereArgs: [ref],
            ));
        return PdfTxnStatus.linked;
      }
      return PdfTxnStatus.duplicate;
    }
    final inserted = await insert(t);
    return inserted ? PdfTxnStatus.added : PdfTxnStatus.duplicate;
  }

  static Future<void> saveBankBalance({
    required String accountKey,
    required int month,
    required String bankName,
    required double opening,
    required double closing,
  }) async {
    final row = <String, Object?>{
      'account_key': accountKey,
      'month': month,
      'bank_name': bankName,
      'opening': opening,
      'closing': closing,
    };
    await writeBackupChange((db) => db.insert(
          'bank_balances',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        ));
    unawaited(CloudSync.pushBankBalance(row));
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
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final row = <String, Object?>{
      'ref': 'manual-$now',
      'amount': amount,
      'type': type,
      'party': party,
      'remark': _norm(remark),
      'date': now,
    };
    await writeBackupChange((db) => db.insert('txns', row));
    unawaited(CloudSync.pushTxn(row));
    unawaited(updateHomeWidget());
  }

  static Future<void> deleteEntries(Iterable<String> refs) async {
    final selected = refs.toSet();
    if (selected.isEmpty) return;
    final owner = CloudSync.uid;
    await writeBackupChange((db) async {
      var deleted = 0;
      for (final ref in selected) {
        final count =
            await db.delete('txns', where: 'ref = ?', whereArgs: [ref]);
        deleted += count;
        if (count > 0 && owner != null) {
          await db.insert(
              _deletedEntries, {'owner_uid': owner, 'ref': ref, 'pending': 1},
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      return deleted;
    }, expectedOwner: owner, atomic: true);
    if (owner != null) unawaited(CloudSync.pushEntryDeletions(owner, selected));
    unawaited(updateHomeWidget());
  }

  static Future<List<String>> pendingEntryDeletions(
      String owner, int limit) async {
    final rows = await (await db).query(_deletedEntries,
        columns: ['ref'],
        where: 'owner_uid = ? AND pending = 1',
        whereArgs: [owner],
        limit: limit);
    return rows.map((row) => row['ref'] as String).toList();
  }

  static Future<void> acknowledgeEntryDeletions(
      String owner, List<String> refs) async {
    final placeholders = List.filled(refs.length, '?').join(',');
    await (await db).update(_deletedEntries, {'pending': 0},
        where: 'owner_uid = ? AND ref IN ($placeholders)',
        whereArgs: [owner, ...refs]);
  }

  static Future<void> restoreFirestoreEntries(
      String owner, Iterable<Rec> rows) async {
    await (await db).transaction((txn) async {
      if (CloudSync.uid != owner) return;
      final deleted = await txn.query(_deletedEntries,
          columns: ['ref'],
          where: 'owner_uid = ?',
          whereArgs: [owner]);
      final deletedRefs = deleted.map((row) => row['ref']).toSet();
      final batch = txn.batch();
      for (final row in rows) {
        if (!deletedRefs.contains(row['ref'])) {
          batch.insert('txns', row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      await batch.commit(noResult: true);
    });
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
    });
    unawaited(CloudSync.pushRemark(party, r));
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
  static Future<List<Rec>> storesInRemark(String remark, int from, int to) async =>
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
      'SELECT * FROM txns WHERE date>=? AND date<? ORDER BY date DESC',
      [from, to]);
}
