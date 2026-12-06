import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'db.dart';

// Keep the stored phase values stable for installations with pending setup.
enum SyncSetup { waiting, authorized, complete }

class LocalSync {
  static const outbox = 'supabase_changes';
  static const setup = 'supabase_sync_setup';

  static const tables = {
    'txns': (key: 'ref', part: "''"),
    'finance_accounts': (key: 'id', part: "''"),
    'payee_map': (key: 'party', part: "''"),
    'bank_balances': (key: 'account_key', part: 'month'),
    'future_payments': (key: 'id', part: "''"),
  };

  static Future<void> create(Database db,
      {bool inheritInstallation = false}) async {
    await db.execute('''
      CREATE TABLE sync_installation (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        device TEXT,
        inherit_legacy INTEGER NOT NULL
      )
    ''');
    await db.insert('sync_installation', {
      'id': 1,
      'inherit_legacy': inheritInstallation ? 1 : 0,
    });
    await db
        .execute('CREATE TABLE sync_new_accounts (owner_uid TEXT PRIMARY KEY)');
    await db.execute('''
      CREATE TABLE $outbox (
        sequence INTEGER PRIMARY KEY AUTOINCREMENT,
        owner_uid TEXT NOT NULL,
        table_name TEXT NOT NULL,
        row_key TEXT NOT NULL,
        key_part TEXT NOT NULL,
        cloud_id TEXT,
        deleted INTEGER NOT NULL,
        seed INTEGER NOT NULL,
        UNIQUE (owner_uid, table_name, row_key, key_part)
      )
    ''');
    await db.execute(
        'CREATE INDEX sync_changes_owner ON $outbox(owner_uid, sequence)');
    await db.execute('''
      CREATE TABLE $setup (
        owner_uid TEXT NOT NULL,
        installation TEXT NOT NULL,
        phase INTEGER NOT NULL,
        tour_seen INTEGER NOT NULL DEFAULT 0,
        last_synced INTEGER,
        revision INTEGER NOT NULL DEFAULT 0,
        inflight TEXT,
        legacy_scan_version INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (owner_uid, installation)
      )
    ''');
    await db.execute('CREATE TABLE sync_capture(blocked INTEGER NOT NULL)');
    await db.insert('sync_capture', {'blocked': 0});

    for (final table in tables.keys) {
      await captureTable(db, table);
    }
  }

  static Future<void> captureTable(Database db, String table) async {
    final (key: key, part: part) = tables[table]!;
    final isPayment = table == 'future_payments';
    for (final operation in ['insert', 'update', 'delete']) {
      final record = operation == 'delete' ? 'old' : 'new';
      final rowPart = part == "''" ? part : '$record.$part';
      final cloudId = isPayment ? '$record.backup_client_id' : 'NULL';
      final sameOwner = isPayment ? 'AND $record.owner_uid = owner_uid' : '';
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS sync_${table}_$operation AFTER $operation ON $table
        WHEN (SELECT blocked FROM sync_capture) = 0
        BEGIN
          INSERT OR REPLACE INTO $outbox
            (owner_uid, table_name, row_key, key_part, cloud_id, deleted, seed)
          SELECT owner_uid, '$table', $record.$key, $rowPart, $cloudId,
            ${operation == 'delete' ? 1 : 0}, 0
          FROM local_account WHERE id = 1 AND owner_uid <> '' $sameOwner;
        END
      ''');
    }
  }

  static Future<void> addLegacyScanVersion(Database db) => db.execute(
        'ALTER TABLE $setup ADD COLUMN legacy_scan_version INTEGER NOT NULL DEFAULT 0',
      );

  static Future<void> pause(DatabaseExecutor db, bool pause) async {
    await db.update('sync_capture', {'blocked': pause ? 1 : 0});
  }

  static Future<String> installation(
      String? legacy, String Function() generate) async {
    return (await DB.db).transaction((txn) async {
      final stored = (await txn.query('sync_installation')).single;
      if (stored['device'] case final String device) return device;
      final device =
          (stored['inherit_legacy'] == 1 ? legacy : null) ?? generate();
      await txn
          .update('sync_installation', {'device': device, 'inherit_legacy': 0});
      return device;
    });
  }

  static const _account = 'owner_uid = ? AND installation = ?';

  static Future<Rec?> state(
      DatabaseExecutor db, String owner, String device) async {
    final rows =
        await db.query(setup, where: _account, whereArgs: [owner, device]);
    return rows.firstOrNull;
  }

  static Future<Rec?> initialize(String owner, String device) async {
    return (await DB.db).transaction((txn) async {
      if (owner.isEmpty || await DB.activeOwner(txn) != owner) return null;
      final current = await state(txn, owner, device);
      final needsSetup =
          current == null || current['phase'] == SyncSetup.waiting.index;
      if (!needsSetup && current['legacy_scan_version'] == 1) return current;
      if (current == null) {
        await txn.insert(setup, {
          'owner_uid': owner,
          'installation': device,
          'phase': SyncSetup.authorized.index,
        });
      }
      // Even a previously completed setup may predate the transaction backfill.
      // The scan and its marker commit together. Only the upload response
      // acknowledges the queued records.
      await _seed(txn, owner, needsSetup ? tables.keys : const ['txns']);
      await txn.update(
          setup,
          {
            'legacy_scan_version': 1,
            if (needsSetup) 'phase': SyncSetup.authorized.index,
          },
          where: _account,
          whereArgs: [owner, device]);
      return state(txn, owner, device);
    });
  }

  static Future<void> _seed(
      DatabaseExecutor db, String owner, Iterable<String> tableNames) async {
    for (final table in tableNames) {
      final (key: key, part: part) = tables[table]!;
      final isPayment = table == 'future_payments';
      final cloudId = isPayment ? 'backup_client_id' : 'NULL';
      // Pre-upgrade rows may be a partial cache. Seed them without replacing
      // rows already on the server, and keep any explicit edits in the outbox.
      await db.rawInsert('''
        INSERT OR IGNORE INTO $outbox
          (owner_uid, table_name, row_key, key_part, cloud_id, deleted, seed)
        SELECT ?, '$table', $key, $part, $cloudId, 0, 1 FROM $table
        ${isPayment ? 'WHERE owner_uid = ?' : ''}
      ''', [owner, if (isPayment) owner]);
    }
  }

  static Future<({int revision, List<int> ids, List<Object?> changes})?>
      prepare(
    String owner,
    String device,
    String Function(int) paymentId, {
    bool financeSupported = true,
  }) async {
    return (await DB.db).transaction((txn) async {
      if (await DB.activeOwner(txn) != owner) return null;
      final current = await state(txn, owner, device);
      if (current == null || current['phase'] == SyncSetup.waiting.index) {
        return null;
      }
      final revision = current['revision'] as int;
      final serialized = current['inflight'] as String?;
      if (serialized != null) {
        final prior = jsonDecode(serialized) as Map<String, dynamic>;
        return (
          revision: revision,
          ids: (prior['ids'] as List).cast<int>(),
          changes: (prior['changes'] as List).cast<Object?>()
        );
      }

      final queued = await txn.query(outbox,
          where: financeSupported
              ? 'owner_uid = ?'
              : '''
            owner_uid = ? AND table_name <> 'finance_accounts'
            AND NOT (table_name = 'txns' AND EXISTS (
              SELECT 1 FROM txns WHERE ref = row_key
                AND (finance_account_id IS NOT NULL OR transfer_account_id IS NOT NULL)
            ))
          ''',
          whereArgs: [owner],
          orderBy: 'sequence',
          limit: 100);
      if (queued.isEmpty) {
        if (current['phase'] == SyncSetup.complete.index) return null;
        if (!financeSupported) {
          final deferred = await txn.query(outbox,
              columns: ['sequence'],
              where: 'owner_uid = ?',
              whereArgs: [owner],
              limit: 1);
          if (deferred.isNotEmpty) return null;
        }
      }
      final ids = <int>[];
      final changes = <Object?>[];
      for (final item in queued) {
        final table = item['table_name'] as String;
        final (key: key, part: part) = tables[table]!;
        final isPayment = table == 'future_payments';
        final rawKey = item['row_key'] as String;
        final lookupKey = isPayment ? int.parse(rawKey) : rawKey;
        final lookupPart =
            part == "''" ? null : int.parse(item['key_part'] as String);
        final fields = <String, Object?>{
          key: lookupKey,
          if (lookupPart != null) part: lookupPart,
        };
        final deleted = item['deleted'] == 1;
        if (!deleted) {
          final lookup = {...fields, if (isPayment) 'owner_uid': owner};
          final rows = await txn.query(table,
              where: lookup.keys.map((column) => '$column = ?').join(' AND '),
              whereArgs: lookup.values.toList());
          // An absent row is never evidence of a deletion.
          if (rows.isEmpty) {
            throw StateError('A pending change has no local record.');
          }
          fields.addAll(rows.single);
        }
        if (isPayment) {
          fields['client_id'] = fields.remove('backup_client_id') ??
              item['cloud_id'] ??
              paymentId(lookupKey as int);
          fields['legacy_local_id'] = fields.remove('id');
          fields.remove('owner_uid');
          if (fields.containsKey('paid')) fields['paid'] = fields['paid'] == 1;
          if (fields.containsKey('reminded')) {
            fields['reminded'] = fields['reminded'] == 1;
          }
        }
        if (table == 'txns' && !financeSupported) {
          fields.remove('finance_account_id');
          fields.remove('transfer_account_id');
        }
        ids.add(item['sequence'] as int);
        changes.add({
          'table': table,
          'row': fields,
          'deleted': deleted,
          'seed': item['seed'] == 1,
        });
      }

      await txn.update(
          setup,
          {
            'revision': revision + 1,
            'inflight': jsonEncode({'ids': ids, 'changes': changes}),
          },
          where: _account,
          whereArgs: [owner, device]);
      return (revision: revision + 1, ids: ids, changes: changes);
    });
  }

  static Future<void> acknowledge(
    String owner,
    String device,
    int revision,
    List<int> ids,
  ) async {
    await (await DB.db).transaction((txn) async {
      final current = await state(txn, owner, device);
      if (current?['revision'] != revision || current?['inflight'] == null) {
        return;
      }
      if (ids.isNotEmpty) {
        await txn.delete(outbox,
            where:
                'owner_uid = ? AND sequence IN (${ids.map((_) => '?').join(',')})',
            whereArgs: [owner, ...ids]);
      }
      final remaining = await txn.query(outbox,
          columns: ['sequence'],
          where: 'owner_uid = ?',
          whereArgs: [owner],
          limit: 1);
      await txn.update(
          setup,
          {
            'inflight': null,
            'last_synced': DateTime.now().millisecondsSinceEpoch,
            if (remaining.isEmpty) 'phase': SyncSetup.complete.index,
          },
          where: _account,
          whereArgs: [owner, device]);
    });
  }

  static Future<bool> pendingDeletion(
      DatabaseExecutor db, String owner, String table, Object id,
      [Object part = '']) async {
    final rows = await db.query(outbox,
        columns: ['sequence'],
        where:
            'owner_uid = ? AND table_name = ? AND row_key = ? AND key_part = ? AND deleted = 1',
        whereArgs: [owner, table, id.toString(), part.toString()],
        limit: 1);
    return rows.isNotEmpty;
  }
}
