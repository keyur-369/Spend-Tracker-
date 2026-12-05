alter table public.sync_devices add column if not exists last_snapshot_revision bigint;

create or replace function public.upload_spend_tracker_snapshot(
  installation uuid,
  snapshot jsonb
) returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  uid text := auth.jwt()->>'sub';
  fields text[] := array['txns', 'payee_map', 'bank_balances', 'future_payments'];
  field text;
  revision bigint := (snapshot->>'revision')::bigint;
  synced_at timestamptz := statement_timestamp();
begin
  if uid is null or installation is null
     or (auth.jwt()->>'iss') is distinct from 'https://securetoken.google.com/spend-tracker-107cd'
     or (auth.jwt()->>'aud') is distinct from 'spend-tracker-107cd' then
    raise insufficient_privilege using message = 'Spend Tracker Firebase token required';
  end if;

  if revision is null or revision <= 0 then
    raise invalid_parameter_value using message = 'Missing snapshot revision';
  end if;

  foreach field in array fields loop
    if jsonb_typeof(snapshot->field) is distinct from 'array' then
      raise invalid_parameter_value using message = 'Incomplete Spend Tracker snapshot';
    end if;
  end loop;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid, 0));
  if exists (select 1 from public.sync_devices
             where owner_uid = uid and device_id <> installation
               and last_push_at is not null) then
    raise exception using errcode = 'ST001', message = 'This backup uses a different installation';
  end if;

  if exists (select 1 from public.sync_devices
             where owner_uid = uid and device_id = installation
               and last_snapshot_revision >= revision) then
    return;
  end if;

  insert into public.txns (owner_uid, ref, amount, type, party, remark, date, account_key, updated_at, deleted_at)
  select uid, incoming.ref, incoming.amount, incoming.type, incoming.party, incoming.remark, incoming.date, incoming.account_key, synced_at, null
  from jsonb_populate_recordset(null::public.txns, snapshot->'txns') incoming
  on conflict (owner_uid, ref) do update set
    amount = excluded.amount,
    type = excluded.type,
    party = excluded.party,
    remark = excluded.remark,
    date = excluded.date,
    account_key = excluded.account_key,
    updated_at = excluded.updated_at,
    deleted_at = null;

  update public.txns stored set deleted_at = synced_at, updated_at = synced_at
  where stored.owner_uid = uid and stored.deleted_at is null
    and not exists (
      select 1
      from jsonb_populate_recordset(null::public.txns, snapshot->'txns') incoming
      where incoming.ref = stored.ref
    );

  insert into public.payee_map (owner_uid, party, remark, updated_at, deleted_at)
  select uid, incoming.party, incoming.remark, synced_at, null
  from jsonb_populate_recordset(null::public.payee_map, snapshot->'payee_map') incoming
  on conflict (owner_uid, party) do update set
    remark = excluded.remark,
    updated_at = excluded.updated_at,
    deleted_at = null;

  update public.payee_map stored set deleted_at = synced_at, updated_at = synced_at
  where stored.owner_uid = uid and stored.deleted_at is null
    and not exists (
      select 1
      from jsonb_populate_recordset(null::public.payee_map, snapshot->'payee_map') incoming
      where incoming.party = stored.party
    );

  insert into public.bank_balances (owner_uid, account_key, month, bank_name, opening, closing, updated_at, deleted_at)
  select uid, incoming.account_key, incoming.month, incoming.bank_name, incoming.opening, incoming.closing, synced_at, null
  from jsonb_populate_recordset(null::public.bank_balances, snapshot->'bank_balances') incoming
  on conflict (owner_uid, account_key, month) do update set
    bank_name = excluded.bank_name,
    opening = excluded.opening,
    closing = excluded.closing,
    updated_at = excluded.updated_at,
    deleted_at = null;

  update public.bank_balances stored set deleted_at = synced_at, updated_at = synced_at
  where stored.owner_uid = uid and stored.deleted_at is null
    and not exists (
      select 1
      from jsonb_populate_recordset(null::public.bank_balances, snapshot->'bank_balances') incoming
      where incoming.account_key = stored.account_key and incoming.month = stored.month
    );

  insert into public.future_payments (owner_uid, client_id, legacy_local_id, name, amount_paise, due_day, paid, reminded, updated_at, deleted_at)
  select uid, incoming.client_id, incoming.legacy_local_id, incoming.name, incoming.amount_paise, incoming.due_day, incoming.paid, incoming.reminded, synced_at, null
  from jsonb_populate_recordset(null::public.future_payments, snapshot->'future_payments') incoming
  on conflict (owner_uid, client_id) do update set
    legacy_local_id = excluded.legacy_local_id,
    name = excluded.name,
    amount_paise = excluded.amount_paise,
    due_day = excluded.due_day,
    paid = excluded.paid,
    reminded = excluded.reminded,
    updated_at = excluded.updated_at,
    deleted_at = null;

  update public.future_payments stored set deleted_at = synced_at, updated_at = synced_at
  where stored.owner_uid = uid and stored.deleted_at is null
    and not exists (
      select 1
      from jsonb_populate_recordset(null::public.future_payments, snapshot->'future_payments') incoming
      where incoming.client_id = stored.client_id
    );

  insert into public.sync_devices (
    owner_uid, device_id, last_push_at, updated_at, last_snapshot_revision
  )
  values (uid, installation, synced_at, synced_at, revision)
  on conflict (owner_uid, device_id) do update
  set last_push_at = excluded.last_push_at,
      updated_at = excluded.updated_at,
      last_snapshot_revision = excluded.last_snapshot_revision;
end;
$$;

revoke all on function public.upload_spend_tracker_snapshot(uuid, jsonb) from public, anon;
grant execute on function public.upload_spend_tracker_snapshot(uuid, jsonb) to authenticated;
