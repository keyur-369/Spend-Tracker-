import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:spend_tracker/db.dart';
import 'package:spend_tracker/local_sync.dart';

const _owner = 'upgrade-test-owner';
const _installation = '1f5bd409-f52e-4f23-b6b2-463a71dd1ee8';
const _ref = 'manual-1712345678901';

Rec _entry(String ref) => {
      'ref': ref,
      'amount': 1.25,
      'type': 'debit',
      'party': 'cash',
      'date': 1712345678901,
    };

Future<void> _legacyV4(String path) async {
  final db = await openDatabase(path, version: 4, onCreate: (db, _) async {
    await db.execute('''CREATE TABLE txns (
      ref TEXT PRIMARY KEY, amount REAL NOT NULL, type TEXT NOT NULL,
      party TEXT NOT NULL, remark TEXT, date INTEGER NOT NULL, account_key TEXT
    )''');
    await db.execute(
        'CREATE TABLE payee_map (party TEXT PRIMARY KEY, remark TEXT NOT NULL)');
    await db.execute('''CREATE TABLE bank_balances (
      account_key TEXT NOT NULL, month INTEGER NOT NULL, bank_name TEXT NOT NULL,
      opening REAL NOT NULL, closing REAL NOT NULL, PRIMARY KEY (account_key, month)
    )''');
    await db.execute('''CREATE TABLE future_payments (
      id INTEGER PRIMARY KEY AUTOINCREMENT, owner_uid TEXT NOT NULL,
      name TEXT NOT NULL, amount_paise INTEGER NOT NULL, due_day INTEGER NOT NULL,
      paid INTEGER NOT NULL DEFAULT 0, reminded INTEGER NOT NULL DEFAULT 0
    )''');
    await db.insert('txns', _entry(_ref));
  });
  await db.close();
}

Future<({int revision, List<int> ids, List<Object?> changes})?> _prepare() =>
    LocalSync.prepare(
        _owner, _installation, (_) => throw StateError('Unexpected payment'));

void main() {
  late Directory directory;
  late String path;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('spend-tracker-legacy-');
    await databaseFactory.setDatabasesPath(directory.path);
    path = paths.join(directory.path, 'spend.db');
  });

  tearDown(() async {
    await (await DB.db).close();
    await databaseFactory.deleteDatabase(path);
    await directory.delete();
  });

  test('restored session queues the legacy entry and retries the same batch',
      () async {
    await _legacyV4(path);
    await DB.activateAccount(_owner, restoredSession: true);
    await LocalSync.initialize(_owner, _installation);
    final first = (await _prepare())!;
    expect(first.changes, [
      {
        'table': 'txns',
        'row': {
          ..._entry(_ref),
          'remark': null,
          'account_key': null,
          'finance_account_id': null,
          'transfer_account_id': null
        },
        'deleted': false,
        'seed': true,
      }
    ]);
    await (await DB.db).close();
    await DB.activateAccount(_owner, restoredSession: true);
    await LocalSync.initialize(_owner, _installation);
    final retry = (await _prepare())!;
    expect(retry.revision, first.revision);
    expect(retry.ids, first.ids);
    expect(retry.changes, first.changes);
    await LocalSync.acknowledge(
        _owner, _installation, retry.revision, retry.ids);
    expect(await _prepare(), isNull);
    final db = await DB.db;
    expect(await db.query('txns', columns: ['ref']), [
      {'ref': _ref}
    ]);
  });

  test('signed-out legacy entries stay local after an unrelated sign-in',
      () async {
    await _legacyV4(path);
    await DB.activateAccount(null, restoredSession: true);
    await DB.activateAccount(_owner);
    final db = await DB.db;
    await LocalSync.initialize(_owner, _installation);
    expect(await db.query('txns'), isEmpty);
    expect((await _prepare())!.changes, isEmpty);
    expect(await db.query('txns_by_owner', columns: ['owner_uid', 'ref']), [
      {'owner_uid': '', 'ref': _ref}
    ]);
  });

  test('v9 accounts already marked complete also backfill preserved rows',
      () async {
    await DB.activateAccount(_owner, restoredSession: true);
    await LocalSync.initialize(_owner, _installation);
    final initial = (await _prepare())!;
    await LocalSync.acknowledge(
        _owner, _installation, initial.revision, initial.ids);
    final db = await DB.db;
    await LocalSync.pause(db, true);
    await db.insert('txns', _entry(_ref));
    await db.insert('txns', _entry('edited-offline'));
    await LocalSync.pause(db, false);
    await db.update('txns', {'amount': 8.75},
        where: 'ref = ?', whereArgs: ['edited-offline']);
    await db.execute(
        'ALTER TABLE ${LocalSync.setup} DROP COLUMN legacy_scan_version');
    await db.setVersion(9);
    await db.close();

    final state = await LocalSync.initialize(_owner, _installation);
    expect(state?['phase'], SyncSetup.complete.index);
    final batch = (await _prepare())!;
    expect(batch.changes, [
      {
        'table': 'txns',
        'row': {
          ..._entry('edited-offline'),
          'amount': 8.75,
          'remark': null,
          'account_key': null,
          'finance_account_id': null,
          'transfer_account_id': null
        },
        'deleted': false,
        'seed': false,
      },
      {
        'table': 'txns',
        'row': {
          ..._entry(_ref),
          'remark': null,
          'account_key': null,
          'finance_account_id': null,
          'transfer_account_id': null
        },
        'deleted': false,
        'seed': true,
      },
    ]);
    await LocalSync.acknowledge(
        _owner, _installation, batch.revision, batch.ids);
    await LocalSync.initialize(_owner, _installation);
    expect(await _prepare(), isNull);
  });

  test('an offline save survives close and is queued exactly once', () async {
    await DB.activateAccount(_owner, restoredSession: true);
    await LocalSync.initialize(_owner, _installation);
    final initial = (await _prepare())!;
    await LocalSync.acknowledge(
        _owner, _installation, initial.revision, initial.ids);
    await DB
        .writeBackupChange((db) => db.insert('txns', _entry('offline-save')));
    await (await DB.db).close();

    await DB.activateAccount(_owner, restoredSession: true);
    await LocalSync.initialize(_owner, _installation);
    final batch = (await _prepare())!;
    expect(batch.changes, [
      {
        'table': 'txns',
        'row': {
          ..._entry('offline-save'),
          'remark': null,
          'account_key': null,
          'finance_account_id': null,
          'transfer_account_id': null
        },
        'deleted': false,
        'seed': false,
      }
    ]);
    await LocalSync.acknowledge(
        _owner, _installation, batch.revision, batch.ids);
    await LocalSync.initialize(_owner, _installation);
    expect(await _prepare(), isNull);
  });
}
