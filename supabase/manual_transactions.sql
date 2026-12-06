begin;

create view public.manual_transactions
with (security_invoker = true, security_barrier = true)
as
select owner_uid, ref, amount, type, party, remark, date, account_key, updated_at
from public.txns
where ref like 'manual-%' and deleted_at is null;

revoke all on public.manual_transactions from public, anon, authenticated;
grant select on public.manual_transactions to authenticated;

comment on view public.manual_transactions is
  'Active manually entered Spend Tracker transactions. Reads use the underlying transaction ownership policies.';

commit;
