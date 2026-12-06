-- Run against a disposable database with the Spend Tracker schema and migrations.
begin;

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"sync-test-a","aud":"spend-tracker-107cd","iss":"https://securetoken.google.com/spend-tracker-107cd","role":"authenticated"}', true);

select public.sync_spend_tracker_changes('11111111-1111-4111-8111-111111111111', 1, '[
  {"table":"txns","seed":true,"deleted":false,"row":{"ref":"kept","amount":1,"type":"debit","party":"cash","date":1}},
  {"table":"txns","seed":true,"deleted":false,"row":{"ref":"edited","amount":2,"type":"debit","party":"cash","date":1}},
  {"table":"txns","seed":true,"deleted":false,"row":{"ref":"deleted","amount":3,"type":"debit","party":"cash","date":1}},
  {"table":"payee_map","seed":true,"deleted":false,"row":{"party":"test","remark":"first"}},
  {"table":"bank_balances","seed":true,"deleted":false,"row":{"account_key":"bank","month":202601,"bank_name":"Test","opening":0,"closing":2}},
  {"table":"future_payments","seed":true,"deleted":false,"row":{"client_id":"11111111-1111-4111-8111-111111111112","name":"Test","amount_paise":100,"due_day":20260101,"paid":false,"reminded":false}}
]');
select public.sync_spend_tracker_changes('11111111-1111-4111-8111-111111111111', 2, '[
  {"table":"txns","seed":false,"deleted":false,"row":{"ref":"edited","amount":4,"type":"debit","party":"cash","date":1}},
  {"table":"txns","seed":false,"deleted":true,"row":{"ref":"deleted"}},
  {"table":"txns","seed":false,"deleted":true,"row":{"ref":"never-uploaded"}},
  {"table":"future_payments","seed":false,"deleted":true,"row":{"client_id":"11111111-1111-4111-8111-111111111112"}}
]');
-- A lost acknowledgement can be retried exactly.
select public.sync_spend_tracker_changes('11111111-1111-4111-8111-111111111111', 2, '[
  {"table":"txns","seed":false,"deleted":false,"row":{"ref":"edited","amount":4,"type":"debit","party":"cash","date":1}},
  {"table":"txns","seed":false,"deleted":true,"row":{"ref":"deleted"}},
  {"table":"txns","seed":false,"deleted":true,"row":{"ref":"never-uploaded"}},
  {"table":"future_payments","seed":false,"deleted":true,"row":{"client_id":"11111111-1111-4111-8111-111111111112"}}
]');
do $$
begin
  for revision in 1..2 loop
    begin
      perform public.sync_spend_tracker_changes('11111111-1111-4111-8111-111111111111', revision, '[
        {"table":"txns","seed":false,"deleted":true,"row":{"ref":"kept"}}
      ]');
      raise exception 'Accepted a stale or mismatched request';
    exception when sqlstate 'PT409' then
      null;
    end;
  end loop;
end;
$$;
-- A fresh installation's partial copy must be harmless.
select public.sync_spend_tracker_changes('11111111-1111-4111-8111-222222222222', 1, '[
  {"table":"txns","seed":true,"deleted":false,"row":{"ref":"edited","amount":99,"type":"debit","party":"cash","date":1}},
  {"table":"txns","seed":true,"deleted":false,"row":{"ref":"deleted","amount":99,"type":"debit","party":"cash","date":1}},
  {"table":"txns","seed":true,"deleted":false,"row":{"ref":"never-uploaded","amount":99,"type":"debit","party":"cash","date":1}}
]');

do $$
begin
  if (select count(*) from public.txns where deleted_at is null) <> 2
     or (select amount from public.txns where ref = 'edited') is distinct from 4::numeric
     or (select deleted_at from public.txns where ref = 'deleted') is null
     or exists (select 1 from public.txns where ref = 'never-uploaded')
     or (select count(*) from public.payee_map) <> 1
     or (select count(*) from public.bank_balances) <> 1
     or (select deleted_at from public.future_payments limit 1) is null then
    raise exception 'Incremental sync changed, duplicated, or resurrected an unrelated record';
  end if;
  begin
    perform public.upload_spend_tracker_snapshot('11111111-1111-4111-8111-111111111111', '{}');
    raise exception 'Old snapshot endpoint still accepted a migrated account';
  exception when sqlstate 'ST002' then
    null;
  end;
end;
$$;

select set_config('request.jwt.claims',
  '{"sub":"sync-test-b","aud":"spend-tracker-107cd","iss":"https://securetoken.google.com/spend-tracker-107cd","role":"authenticated"}', true);
select public.sync_spend_tracker_changes('11111111-1111-4111-8111-111111111111', 1, '[
  {"table":"txns","seed":false,"deleted":false,"row":{"owner_uid":"sync-test-a","ref":"edited","amount":6,"type":"debit","party":"cash","date":1}}
]');
do $$
begin
  if (select count(*) from public.txns) <> 1
     or (select amount from public.txns where ref = 'edited') is distinct from 6::numeric
     or (select count(*) from public.sync_deleted_records) <> 0 then
    raise exception 'Sync did not isolate Firebase accounts';
  end if;
end;
$$;

select set_config('request.jwt.claims',
  '{"sub":"sync-test-legacy","aud":"spend-tracker-107cd","iss":"https://securetoken.google.com/spend-tracker-107cd","role":"authenticated"}', true);
select public.upload_spend_tracker_snapshot('11111111-1111-4111-8111-111111111111',
  '{"revision":1,"txns":[{"ref":"keep-me","amount":1,"type":"debit","party":"cash","date":1}],"payee_map":[],"bank_balances":[],"future_payments":[]}');
do $$
begin
  begin
    perform public.upload_spend_tracker_snapshot('11111111-1111-4111-8111-111111111111',
      '{"revision":2,"txns":[],"payee_map":[],"bank_balances":[],"future_payments":[]}');
    raise exception 'Legacy upload accepted a partial cache';
  exception when sqlstate 'ST002' then
    null;
  end;
  if (select count(*) from public.txns where deleted_at is null) <> 1 then
    raise exception 'Legacy upload did not preserve existing cloud data';
  end if;
end;
$$;

rollback;
