create function finance_private.is_google_session()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select coalesce(
    auth.uid() is not null
    and auth.jwt() ->> 'role' = 'authenticated'
    and auth.jwt() -> 'app_metadata' ->> 'provider' = 'google'
    and auth.jwt() ->> 'is_anonymous' = 'false'
    and auth.jwt() -> 'amr' @> '[{"method":"oauth"}]'::jsonb,
    false
  );
$$;

revoke all on function finance_private.is_google_session() from public, anon, authenticated, service_role;
grant execute on function finance_private.is_google_session() to authenticated;

create table finance_private.financial_accounts (
  id uuid primary key,
  user_id uuid not null references finance_private.profiles (user_id),
  name text not null check (name ~ '[^[:space:]]'),
  account_type text not null check (account_type in ('bank', 'cash', 'e_wallet', 'other')),
  opening_date date not null check (isfinite(opening_date)),
  opening_amount_baisa bigint not null check (opening_amount_baisa >= 0),
  created_at timestamptz not null default now(),
  deactivated_on date check (isfinite(deactivated_on) and deactivated_on >= opening_date),
  unique (user_id, id)
);

create table finance_private.categories (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references finance_private.profiles (user_id),
  name text not null check (name ~ '[^[:space:]]'),
  kind text not null check (kind in ('income', 'expense')),
  is_archived boolean not null default false,
  unique (user_id, id)
);

create table finance_private.obligations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references finance_private.profiles (user_id),
  kind text not null check (kind in ('entrusted', 'receivable', 'payable')),
  counterparty text not null check (counterparty ~ '[^[:space:]]'),
  account_id uuid,
  opening_outstanding_baisa bigint check (opening_outstanding_baisa > 0),
  original_amount_baisa bigint check (original_amount_baisa > 0),
  original_on date check (isfinite(original_on)),
  due_on date check (isfinite(due_on)),
  notes text,
  unique (user_id, id),
  foreign key (user_id, account_id) references finance_private.financial_accounts (user_id, id),
  check ((kind = 'entrusted') = (account_id is not null)),
  check (kind = 'entrusted' or original_amount_baisa >= opening_outstanding_baisa)
);

create index obligations_owner_account_idx on finance_private.obligations (user_id, account_id)
  where account_id is not null;

create table finance_private.savings_goals (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references finance_private.profiles (user_id),
  name text not null check (name ~ '[^[:space:]]'),
  starting_allocation_baisa bigint not null check (starting_allocation_baisa >= 0),
  target_baisa bigint check (target_baisa > 0),
  target_on date check (isfinite(target_on)),
  is_archived boolean not null default false,
  unique (user_id, id)
);

alter table finance_private.financial_accounts enable row level security;
alter table finance_private.categories enable row level security;
alter table finance_private.obligations enable row level security;
alter table finance_private.savings_goals enable row level security;

revoke all on finance_private.financial_accounts, finance_private.categories,
  finance_private.obligations, finance_private.savings_goals from public, anon, authenticated, service_role;

grant select (id, user_id, name, account_type, opening_amount_baisa),
  insert (id, user_id, name, account_type, opening_date, opening_amount_baisa)
  on finance_private.financial_accounts to authenticated;
grant select (user_id, name, kind), insert (user_id, name, kind)
  on finance_private.categories to authenticated;
grant select (id, user_id, kind, counterparty, account_id, opening_outstanding_baisa,
    original_amount_baisa, original_on, due_on, notes),
  insert (user_id, kind, counterparty, account_id, opening_outstanding_baisa,
    original_amount_baisa, original_on, due_on, notes)
  on finance_private.obligations to authenticated;
grant select (id, user_id, name, starting_allocation_baisa, target_baisa, target_on),
  insert (user_id, name, starting_allocation_baisa, target_baisa, target_on)
  on finance_private.savings_goals to authenticated;

create policy accounts_read_own on finance_private.financial_accounts for select to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy accounts_insert_own on finance_private.financial_accounts for insert to authenticated
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy categories_read_own on finance_private.categories for select to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy categories_insert_own on finance_private.categories for insert to authenticated
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy obligations_read_own on finance_private.obligations for select to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy obligations_insert_own on finance_private.obligations for insert to authenticated
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy savings_read_own on finance_private.savings_goals for select to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy savings_insert_own on finance_private.savings_goals for insert to authenticated
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));

grant select (opening_date, data_version), update (opening_date, data_version)
  on finance_private.profiles to authenticated;
create policy profiles_finalize_own on finance_private.profiles for update to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (
    user_id = (select auth.uid())
    and (select finance_private.is_google_session())
    and opening_date is not null
    and isfinite(opening_date)
    and data_version > 0
  );
