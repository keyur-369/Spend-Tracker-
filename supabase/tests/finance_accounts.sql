-- Run against a disposable Supabase project after finance_accounts.sql.
begin;
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"finance-test-a","aud":"spend-tracker-107cd","iss":"https://securetoken.google.com/spend-tracker-107cd","role":"authenticated"}', true);

select public.sync_spend_tracker_changes('d3448d73-037a-45ab-a652-29bc8ed476ed', 1, '[
  {"table":"finance_accounts","seed":false,"deleted":false,"row":{"id":"test-bank","name":"Test bank","kind":"bank","opening_paise":10000,"icon":1,"color":0,"created_ms":1,"updated_ms":1,"archived":0}},
  {"table":"finance_accounts","seed":false,"deleted":false,"row":{"id":"test-card","name":"Test card","kind":"creditCard","opening_paise":0,"icon":2,"color":1,"created_ms":1,"updated_ms":1,"archived":0}},
  {"table":"txns","seed":false,"deleted":false,"row":{"ref":"test-purchase","amount":25,"type":"debit","party":"online","date":1,"finance_account_id":"test-card"}},
  {"table":"txns","seed":false,"deleted":false,"row":{"ref":"test-repayment","amount":25,"type":"self","party":"bank to card","date":1,"finance_account_id":"test-bank","transfer_account_id":"test-card"}}
]');
-- Older clients omit the account keys when editing a synchronized row.
select public.sync_spend_tracker_changes('d3448d73-037a-45ab-a652-29bc8ed476ed', 2, '[
  {"table":"txns","seed":false,"deleted":false,"row":{"ref":"test-purchase","amount":25,"type":"debit","party":"online","remark":"food","date":1}}
]');
-- Repeat this batch to simulate a lost acknowledgement.
select public.sync_spend_tracker_changes('d3448d73-037a-45ab-a652-29bc8ed476ed', 2, '[
  {"table":"txns","seed":false,"deleted":false,"row":{"ref":"test-purchase","amount":25,"type":"debit","party":"online","remark":"food","date":1}}
]');

do $$
begin
  if (select count(*) from public.finance_accounts) <> 2
    or (select count(*) from public.txns where ref in ('test-purchase', 'test-repayment')) <> 2
    or (select finance_account_id from public.txns where ref = 'test-purchase') is distinct from 'test-card'
    or (select transfer_account_id from public.txns where ref = 'test-repayment') is distinct from 'test-card'
    or (select type from public.txns where ref = 'test-repayment') is distinct from 'self' then
    raise exception 'Account links, transfers or idempotency failed';
  end if;
end;
$$;

select set_config('request.jwt.claims',
  '{"sub":"finance-test-b","aud":"spend-tracker-107cd","iss":"https://securetoken.google.com/spend-tracker-107cd","role":"authenticated"}', true);
do $$
begin
  if exists (select from public.finance_accounts where id in ('test-bank', 'test-card')) then
    raise exception 'Another Firebase UID can read these accounts';
  end if;
  update public.finance_accounts set archived = 1 where id = 'test-card';
  if found then
    raise exception 'Another Firebase UID can edit this account';
  end if;
end;
$$;
rollback;
