-- Apply after sync_spend_tracker_changes.sql. Existing rows retain NULL account links.
begin;

alter table public.txns add column if not exists finance_account_id text;
alter table public.txns add column if not exists transfer_account_id text;

create table if not exists public.finance_accounts (
  owner_uid text not null,
  id text not null check (char_length(id) between 1 and 100),
  name text not null check (char_length(btrim(name)) between 1 and 100),
  kind text not null check (kind in ('cash', 'bank', 'creditCard', 'wallet', 'custom')),
  opening_paise bigint not null check (opening_paise between -999999999999 and 999999999999),
  icon integer not null check (icon between 0 and 4),
  color integer not null check (color between 0 and 3),
  created_ms bigint not null,
  updated_ms bigint not null,
  archived integer not null default 0 check (archived in (0, 1)),
  primary key (owner_uid, id)
);

alter table public.finance_accounts enable row level security;
revoke all on public.finance_accounts from public, anon, authenticated;
grant select, insert, update on public.finance_accounts to authenticated;

drop policy if exists finance_accounts_read on public.finance_accounts;
create policy finance_accounts_read on public.finance_accounts
  for select to authenticated
  using (private.spendtracker_owns_uid(owner_uid));

drop policy if exists finance_accounts_insert on public.finance_accounts;
create policy finance_accounts_insert on public.finance_accounts
  for insert to authenticated
  with check (private.spendtracker_owns_uid(owner_uid));

drop policy if exists finance_accounts_update on public.finance_accounts;
create policy finance_accounts_update on public.finance_accounts
  for update to authenticated
  using (private.spendtracker_owns_uid(owner_uid))
  with check (private.spendtracker_owns_uid(owner_uid));

create or replace function public.sync_spend_tracker_changes(
  installation uuid, revision bigint, changes jsonb
) returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  uid text := auth.jwt()->>'sub';
  synced_at timestamptz := statement_timestamp();
  change jsonb;
  payload jsonb;
  target_key jsonb;
  previous_revision bigint;
  previous_fingerprint text;
  fingerprint text := pg_catalog.md5(changes::text);
begin
  if uid is null or not private.spendtracker_owns_uid(uid) then
    raise insufficient_privilege using message = 'Spend Tracker Firebase token required';
  end if;
  if installation is null or revision is null or revision <= 0
     or jsonb_typeof(changes) is distinct from 'array' then
    raise invalid_parameter_value using message = 'Invalid change batch';
  end if;
  if jsonb_array_length(changes) > 100 then
    raise invalid_parameter_value using message = 'Too many changes';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid, 0));
  select last_change_revision, last_change_fingerprint
    into previous_revision, previous_fingerprint
    from public.sync_devices where owner_uid = uid and device_id = installation;
  if previous_revision = revision and previous_fingerprint = fingerprint then
    return;
  end if;
  if previous_revision >= revision then
    raise exception using errcode = 'PT409', message = 'Sync revision conflicts with an acknowledged batch';
  end if;

  for change in select value from jsonb_array_elements(changes) loop
    payload := change->'row';
    if jsonb_typeof(payload) is distinct from 'object'
       or jsonb_typeof(change->'deleted') is distinct from 'boolean'
       or jsonb_typeof(change->'seed') is distinct from 'boolean' then
      raise invalid_parameter_value using message = 'Invalid change';
    end if;

    case change->>'table'
      when 'finance_accounts' then
        if (change->>'deleted')::boolean then
          raise invalid_parameter_value using message = 'Accounts must be archived';
        end if;
        insert into public.finance_accounts as stored
          (owner_uid, id, name, kind, opening_paise, icon, color, created_ms, updated_ms, archived)
        select uid, incoming.id, incoming.name, incoming.kind, incoming.opening_paise,
          incoming.icon, incoming.color, incoming.created_ms, incoming.updated_ms, incoming.archived
        from jsonb_populate_record(null::public.finance_accounts, payload) incoming
        on conflict (owner_uid, id) do update set
          name = excluded.name,
          kind = excluded.kind,
          opening_paise = excluded.opening_paise,
          icon = excluded.icon,
          color = excluded.color,
          updated_ms = excluded.updated_ms,
          archived = excluded.archived
        where not (change->>'seed')::boolean;
      when 'txns' then
        if (payload->>'finance_account_id' is not null and
            char_length(payload->>'finance_account_id') not between 1 and 100)
          or (payload->>'transfer_account_id' is not null and
            (char_length(payload->>'transfer_account_id') not between 1 and 100
              or payload->>'type' is distinct from 'self'
              or payload->>'transfer_account_id' = payload->>'finance_account_id')) then
          raise invalid_parameter_value using message = 'Invalid transaction account links';
        end if;
        select jsonb_build_array(incoming.ref) into target_key
        from jsonb_populate_record(null::public.txns, payload) incoming;
        if target_key @> '[null]'::jsonb then
          raise invalid_parameter_value using message = 'Missing record ID';
        end if;
        if (change->>'deleted')::boolean then
          insert into public.sync_deleted_records (owner_uid, table_name, record_key)
          values (uid, 'txns', target_key) on conflict do nothing;
          update public.txns stored set deleted_at = synced_at, updated_at = synced_at
          from jsonb_populate_record(null::public.txns, payload) incoming
          where stored.owner_uid = uid and stored.deleted_at is null
            and stored.ref = incoming.ref;
        elsif not exists (
          select 1 from public.sync_deleted_records deleted
          where deleted.owner_uid = uid and deleted.table_name = 'txns'
            and deleted.record_key = target_key
        ) then
          insert into public.txns as stored (owner_uid, ref, amount, type, party, remark, date, account_key, finance_account_id, transfer_account_id, updated_at, deleted_at)
          select uid, incoming.ref, incoming.amount, incoming.type, incoming.party, incoming.remark, incoming.date, incoming.account_key, incoming.finance_account_id, incoming.transfer_account_id, synced_at, null
          from jsonb_populate_record(null::public.txns, payload) incoming
          on conflict (owner_uid, ref) do update set
            amount = excluded.amount,
            type = excluded.type,
            party = excluded.party,
            remark = excluded.remark,
            date = excluded.date,
            account_key = excluded.account_key,
            finance_account_id = case when payload ? 'finance_account_id' then excluded.finance_account_id else stored.finance_account_id end,
            transfer_account_id = case when payload ? 'transfer_account_id' then excluded.transfer_account_id else stored.transfer_account_id end,
            updated_at = excluded.updated_at
          where not (change->>'seed')::boolean and stored.deleted_at is null;
        end if;
      when 'payee_map' then
        select jsonb_build_array(incoming.party) into target_key
        from jsonb_populate_record(null::public.payee_map, payload) incoming;
        if target_key @> '[null]'::jsonb then
          raise invalid_parameter_value using message = 'Missing record ID';
        end if;
        if (change->>'deleted')::boolean then
          insert into public.sync_deleted_records (owner_uid, table_name, record_key)
          values (uid, 'payee_map', target_key) on conflict do nothing;
          update public.payee_map stored set deleted_at = synced_at, updated_at = synced_at
          from jsonb_populate_record(null::public.payee_map, payload) incoming
          where stored.owner_uid = uid and stored.deleted_at is null
            and stored.party = incoming.party;
        elsif not exists (
          select 1 from public.sync_deleted_records deleted
          where deleted.owner_uid = uid and deleted.table_name = 'payee_map'
            and deleted.record_key = target_key
        ) then
          insert into public.payee_map as stored (owner_uid, party, remark, updated_at, deleted_at)
          select uid, incoming.party, incoming.remark, synced_at, null
          from jsonb_populate_record(null::public.payee_map, payload) incoming
          on conflict (owner_uid, party) do update set
            remark = excluded.remark,
            updated_at = excluded.updated_at
          where not (change->>'seed')::boolean and stored.deleted_at is null;
        end if;
      when 'bank_balances' then
        select jsonb_build_array(incoming.account_key, incoming.month) into target_key
        from jsonb_populate_record(null::public.bank_balances, payload) incoming;
        if target_key @> '[null]'::jsonb then
          raise invalid_parameter_value using message = 'Missing record ID';
        end if;
        if (change->>'deleted')::boolean then
          insert into public.sync_deleted_records (owner_uid, table_name, record_key)
          values (uid, 'bank_balances', target_key) on conflict do nothing;
          update public.bank_balances stored set deleted_at = synced_at, updated_at = synced_at
          from jsonb_populate_record(null::public.bank_balances, payload) incoming
          where stored.owner_uid = uid and stored.deleted_at is null
            and stored.account_key = incoming.account_key and stored.month = incoming.month;
        elsif not exists (
          select 1 from public.sync_deleted_records deleted
          where deleted.owner_uid = uid and deleted.table_name = 'bank_balances'
            and deleted.record_key = target_key
        ) then
          insert into public.bank_balances as stored (owner_uid, account_key, month, bank_name, opening, closing, updated_at, deleted_at)
          select uid, incoming.account_key, incoming.month, incoming.bank_name, incoming.opening, incoming.closing, synced_at, null
          from jsonb_populate_record(null::public.bank_balances, payload) incoming
          on conflict (owner_uid, account_key, month) do update set
            bank_name = excluded.bank_name,
            opening = excluded.opening,
            closing = excluded.closing,
            updated_at = excluded.updated_at
          where not (change->>'seed')::boolean and stored.deleted_at is null;
        end if;
      when 'future_payments' then
        select jsonb_build_array(incoming.client_id) into target_key
        from jsonb_populate_record(null::public.future_payments, payload) incoming;
        if target_key @> '[null]'::jsonb then
          raise invalid_parameter_value using message = 'Missing record ID';
        end if;
        if (change->>'deleted')::boolean then
          insert into public.sync_deleted_records (owner_uid, table_name, record_key)
          values (uid, 'future_payments', target_key) on conflict do nothing;
          update public.future_payments stored set deleted_at = synced_at, updated_at = synced_at
          from jsonb_populate_record(null::public.future_payments, payload) incoming
          where stored.owner_uid = uid and stored.deleted_at is null
            and stored.client_id = incoming.client_id;
        elsif not exists (
          select 1 from public.sync_deleted_records deleted
          where deleted.owner_uid = uid and deleted.table_name = 'future_payments'
            and deleted.record_key = target_key
        ) then
          insert into public.future_payments as stored (owner_uid, client_id, legacy_local_id, name, amount_paise, due_day, paid, reminded, updated_at, deleted_at)
          select uid, incoming.client_id, incoming.legacy_local_id, incoming.name, incoming.amount_paise, incoming.due_day, incoming.paid, incoming.reminded, synced_at, null
          from jsonb_populate_record(null::public.future_payments, payload) incoming
          on conflict (owner_uid, client_id) do update set
            legacy_local_id = excluded.legacy_local_id,
            name = excluded.name,
            amount_paise = excluded.amount_paise,
            due_day = excluded.due_day,
            paid = excluded.paid,
            reminded = excluded.reminded,
            updated_at = excluded.updated_at
          where not (change->>'seed')::boolean and stored.deleted_at is null;
        end if;
      else
        raise invalid_parameter_value using message = 'Unknown sync table';
    end case;
  end loop;

  insert into public.sync_devices (
    owner_uid, device_id, last_push_at, updated_at, last_change_revision, last_change_fingerprint
  )
  values (uid, installation, synced_at, synced_at, revision, fingerprint)
  on conflict (owner_uid, device_id) do update set
    last_push_at = excluded.last_push_at,
    updated_at = excluded.updated_at,
    last_change_revision = excluded.last_change_revision,
    last_change_fingerprint = excluded.last_change_fingerprint;
end;
$$;

revoke all on function public.sync_spend_tracker_changes(uuid, bigint, jsonb) from public, anon;
grant execute on function public.sync_spend_tracker_changes(uuid, bigint, jsonb) to authenticated;

notify pgrst, 'reload schema';
commit;
