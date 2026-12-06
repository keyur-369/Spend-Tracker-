create table public.firebase_connection_checks (
  owner_uid text primary key,
  verified_at timestamptz not null default now()
);

alter table public.firebase_connection_checks enable row level security;

revoke all on table public.firebase_connection_checks from public, anon, authenticated;
grant select on table public.firebase_connection_checks to authenticated;
grant insert (owner_uid) on table public.firebase_connection_checks to authenticated;

create policy firebase_connection_checks_select_owner
  on public.firebase_connection_checks for select to authenticated
  using ((select private.spendtracker_owns_uid(owner_uid)));

create policy firebase_connection_checks_insert_owner
  on public.firebase_connection_checks for insert to authenticated
  with check ((select private.spendtracker_owns_uid(owner_uid)));
