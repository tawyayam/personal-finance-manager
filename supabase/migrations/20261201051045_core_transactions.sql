create table finance_private.financial_transactions (
  id uuid primary key,
  user_id uuid not null references finance_private.profiles (user_id),
  kind text not null,
  amount_baisa bigint not null check (amount_baisa > 0),
  effective_on date not null check (isfinite(effective_on)),
  description text not null check (description ~ '[^[:space:]]'),
  notes text,
  source_account_id uuid,
  destination_account_id uuid,
  category_id uuid,
  obligation_id uuid,
  goal_id uuid,
  voided_at timestamptz,
  unique (user_id, id),
  foreign key (user_id, source_account_id) references finance_private.financial_accounts (user_id, id),
  foreign key (user_id, destination_account_id) references finance_private.financial_accounts (user_id, id),
  foreign key (user_id, category_id) references finance_private.categories (user_id, id),
  foreign key (user_id, obligation_id) references finance_private.obligations (user_id, id),
  foreign key (user_id, goal_id) references finance_private.savings_goals (user_id, id),
  constraint core_transaction_shape check (
    obligation_id is null and goal_id is null and (
      (kind = 'income' and source_account_id is null and destination_account_id is not null and category_id is not null)
      or (kind = 'expense' and source_account_id is not null and destination_account_id is null and category_id is not null)
      or (kind = 'transfer' and source_account_id is not null and destination_account_id is not null
        and source_account_id <> destination_account_id and category_id is null)
    )
  )
);

create index transactions_owner_date_idx on finance_private.financial_transactions (user_id, effective_on desc, id desc);
create index transactions_source_date_idx on finance_private.financial_transactions (user_id, source_account_id, effective_on)
  where source_account_id is not null;
create index transactions_destination_date_idx on finance_private.financial_transactions (user_id, destination_account_id, effective_on)
  where destination_account_id is not null;
create index transactions_category_idx on finance_private.financial_transactions (user_id, category_id)
  where category_id is not null;

create table finance_private.transaction_revisions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references finance_private.profiles (user_id),
  transaction_id uuid not null,
  action text not null check (action in ('edit', 'void')),
  changed_at timestamptz not null default now(),
  previous_values jsonb not null check (jsonb_typeof(previous_values) = 'object'),
  foreign key (user_id, transaction_id) references finance_private.financial_transactions (user_id, id)
);

create index transaction_revisions_history_idx
  on finance_private.transaction_revisions (user_id, transaction_id, changed_at);

alter table finance_private.financial_transactions enable row level security;
alter table finance_private.transaction_revisions enable row level security;

revoke all on finance_private.financial_transactions, finance_private.transaction_revisions
  from public, anon, authenticated, service_role;

grant select on finance_private.financial_transactions to authenticated;
grant insert (id, user_id, kind, amount_baisa, effective_on, description, notes, source_account_id, destination_account_id, category_id),
  update (kind, amount_baisa, effective_on, description, notes, source_account_id, destination_account_id, category_id, voided_at)
  on finance_private.financial_transactions to authenticated;
grant insert (user_id, transaction_id, action, previous_values) on finance_private.transaction_revisions to authenticated;
grant select (opening_date, created_at, deactivated_on), update (name, account_type, opening_amount_baisa, deactivated_on)
  on finance_private.financial_accounts to authenticated;
grant select (id, is_archived), insert (id), update (name, is_archived)
  on finance_private.categories to authenticated;

create policy transactions_read_own on finance_private.financial_transactions for select to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy transactions_insert_own on finance_private.financial_transactions for insert to authenticated
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy transactions_update_own on finance_private.financial_transactions for update to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy revisions_insert_own on finance_private.transaction_revisions for insert to authenticated
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy accounts_update_own on finance_private.financial_accounts for update to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy categories_update_own on finance_private.categories for update to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));

-- Date-only accounting groups all movements on a date before checking its closing balance.
create function finance_private.account_closing_balances(account_id uuid)
returns table (effective_on date, closing_baisa numeric)
language sql
stable
security invoker
set search_path = ''
as $$
  with movements as (
    select a.opening_date as effective_on, a.opening_amount_baisa::numeric as delta
    from finance_private.financial_accounts a
    where a.user_id = (select auth.uid()) and a.id = account_id
    union all
    select t.effective_on, t.amount_baisa::numeric
    from finance_private.financial_transactions t
    where t.user_id = (select auth.uid()) and t.destination_account_id = account_id and t.voided_at is null
    union all
    select t.effective_on, -t.amount_baisa::numeric
    from finance_private.financial_transactions t
    where t.user_id = (select auth.uid()) and t.source_account_id = account_id and t.voided_at is null
  ), daily as (
    select movements.effective_on, sum(delta) as delta from movements group by movements.effective_on
  )
  select daily.effective_on, sum(delta) over (order by daily.effective_on)
  from daily;
$$;

create function finance_private.validate_account_history(account_id uuid, from_on date)
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  invalid_on date;
  account_name text;
  deactivated_on date;
begin
  select a.name, a.deactivated_on into strict account_name, deactivated_on
  from finance_private.financial_accounts a
  where a.user_id = auth.uid() and a.id = account_id;

  select min(b.effective_on) into invalid_on
  from finance_private.account_closing_balances(account_id) b
  where b.effective_on >= from_on and b.closing_baisa < 0;
  if invalid_on is not null then
    raise exception 'Negative closing balance' using errcode = 'PT422',
      detail = jsonb_build_object('account', account_name, 'date', invalid_on)::text;
  end if;

  if deactivated_on is not null and exists (
    select 1 from finance_private.account_closing_balances(account_id) b
    where b.effective_on > deactivated_on
      or (b.effective_on = (select max(earlier.effective_on)
          from finance_private.account_closing_balances(account_id) earlier where earlier.effective_on <= deactivated_on)
        and b.closing_baisa <> 0)
  ) then
    raise exception 'Account must close at zero with no later movements' using errcode = 'P5001',
      detail = jsonb_build_object('account', account_name, 'date', deactivated_on)::text;
  end if;
end;
$$;

create function finance_private.lock_core_workspace()
returns finance_private.profiles
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles;
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select p.user_id, p.opening_date, p.data_version into workspace
  from finance_private.profiles p where p.user_id = auth.uid() for update;
  if workspace.opening_date is null then
    raise exception 'Complete workspace setup' using errcode = 'P5002';
  end if;
  return workspace;
end;
$$;

create function finance_private.require_workspace_version(expected_version text, current_version bigint)
returns void
language plpgsql
immutable
security invoker
set search_path = ''
as $$
begin
  if expected_version is distinct from current_version::text then
    raise exception 'Workspace version has changed' using errcode = 'PT409';
  end if;
end;
$$;

create function public.save_core_account(operation text, account_id uuid, payload jsonb, expected_version text)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  account finance_private.financial_accounts;
  account_name text;
  account_kind text;
  opening_on date;
  opening_amount bigint;
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  available_at_opening numeric;
  allocations numeric;
begin
  if account_id is null or operation is null or operation not in ('create', 'details', 'opening', 'deactivate') then
    raise exception 'Invalid account operation' using errcode = '22023';
  end if;

  select a.* into account from finance_private.financial_accounts a where a.user_id = owner_id and a.id = account_id;
  if operation in ('create', 'details') then
    account_name := finance_private.setup_text(payload -> 'name');
    account_kind := payload ->> 'account_type';
    if account_name is null or account_kind is null or account_kind not in ('bank', 'cash', 'e_wallet', 'other') then
      raise exception 'Invalid account details' using errcode = '22023';
    end if;
  end if;
  if operation in ('create', 'opening') then
    opening_amount := finance_private.setup_baisa(payload -> 'amount_baisa');
    if opening_amount is null then
      raise exception 'Opening amount required' using errcode = '22023';
    end if;
  end if;
  if operation = 'create' then
    opening_on := finance_private.setup_date(payload -> 'opening_date');
    if opening_on is null or opening_on < workspace.opening_date or opening_on > today then
      raise exception 'Invalid account opening date' using errcode = 'P5003';
    end if;
    if account.id is not null then
      if (account.name, account.account_type, account.opening_date, account.opening_amount_baisa)
        is not distinct from (account_name, account_kind, opening_on, opening_amount) then
        return account.id;
      end if;
      raise exception 'Account identifier already used' using errcode = 'PT409';
    end if;
  elsif account.id is null then
    raise exception 'Account unavailable' using errcode = 'PT404';
  end if;

  perform finance_private.require_workspace_version(expected_version, workspace.data_version);
  case operation
    when 'create' then
      insert into finance_private.financial_accounts (id, user_id, name, account_type, opening_date, opening_amount_baisa)
      values (account_id, owner_id, account_name, account_kind, opening_on, opening_amount);
    when 'details' then
      update finance_private.financial_accounts set name = account_name, account_type = account_kind
      where id = account_id and user_id = owner_id;
    when 'opening' then
      update finance_private.financial_accounts set opening_amount_baisa = opening_amount
      where id = account_id and user_id = owner_id;
      perform finance_private.validate_account_history(account_id, account.opening_date);

      -- Reapply the setup allocation cap only when the workspace opening snapshot changes.
      -- A liability can exceed opening cash if the opening allocation is zero.
      if account.opening_date = workspace.opening_date then
        select coalesce(sum(a.opening_amount_baisa), 0) - (
          select coalesce(sum(o.opening_outstanding_baisa), 0) from finance_private.obligations o
          where o.user_id = owner_id and o.kind in ('entrusted', 'payable')
        ) into available_at_opening
        from finance_private.financial_accounts a
        where a.user_id = owner_id and a.opening_date = workspace.opening_date;
        select coalesce(sum(s.starting_allocation_baisa), 0) into allocations
        from finance_private.savings_goals s where s.user_id = owner_id;
        if allocations > greatest(available_at_opening, 0) then
          raise exception 'Opening allocations exceed available funds' using errcode = 'P5004';
        end if;
      end if;
    when 'deactivate' then
      if account.deactivated_on is not null then
        return account.id;
      end if;
      update finance_private.financial_accounts set deactivated_on = today
      where id = account_id and user_id = owner_id;
      perform finance_private.validate_account_history(account_id, account.opening_date);
  end case;

  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return account_id;
end;
$$;

create function public.save_core_category(operation text, category_key uuid, payload jsonb, expected_version text)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  category finance_private.categories;
  category_name text;
  category_kind text;
begin
  if category_key is null or operation is null or operation not in ('create', 'rename', 'archive') then
    raise exception 'Invalid category operation' using errcode = '22023';
  end if;
  select c.* into category from finance_private.categories c where c.id = category_key and c.user_id = owner_id;
  if operation in ('create', 'rename') then
    category_name := finance_private.setup_text(payload -> 'name');
    if category_name is null then
      raise exception 'Category name required' using errcode = '22023';
    end if;
  end if;
  if operation = 'create' then
    category_kind := payload ->> 'kind';
    if category_kind is null or category_kind not in ('income', 'expense') then
      raise exception 'Invalid category kind' using errcode = '22023';
    end if;
    if category.id is not null then
      if (category.name, category.kind) is not distinct from (category_name, category_kind) then
        return category.id;
      end if;
      raise exception 'Category identifier already used' using errcode = 'PT409';
    end if;
  elsif category.id is null then
    raise exception 'Category unavailable' using errcode = 'PT404';
  end if;

  perform finance_private.require_workspace_version(expected_version, workspace.data_version);
  case operation
    when 'create' then
      insert into finance_private.categories (id, user_id, name, kind)
      values (category_key, owner_id, category_name, category_kind);
    when 'rename' then
      update finance_private.categories set name = category_name where id = category_key and user_id = owner_id;
    when 'archive' then
      update finance_private.categories set is_archived = true where id = category_key and user_id = owner_id;
  end case;
  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return category_key;
end;
$$;

create function public.save_core_transaction(operation text, transaction_key uuid, payload jsonb, expected_version text)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  previous finance_private.financial_transactions;
  proposed finance_private.financial_transactions;
  matching_category finance_private.categories;
  affected record;
begin
  if transaction_key is null or operation is null or operation not in ('create', 'edit', 'void') then
    raise exception 'Invalid transaction operation' using errcode = '22023';
  end if;
  select t.* into previous from finance_private.financial_transactions t
  where t.user_id = owner_id and t.id = transaction_key;

  if operation in ('create', 'edit') then
    proposed.kind := payload ->> 'kind';
    proposed.amount_baisa := finance_private.setup_baisa(payload -> 'amount_baisa');
    proposed.effective_on := finance_private.setup_date(payload -> 'effective_on');
    proposed.description := finance_private.setup_text(payload -> 'description');
    proposed.notes := finance_private.setup_text(payload -> 'notes');
    proposed.source_account_id := (payload ->> 'source_account_id')::uuid;
    proposed.destination_account_id := (payload ->> 'destination_account_id')::uuid;
    proposed.category_id := (payload ->> 'category_id')::uuid;
    if proposed.amount_baisa is null or proposed.amount_baisa <= 0 or proposed.description is null
      or proposed.kind is null or proposed.kind not in ('income', 'expense', 'transfer') then
      raise exception 'Invalid transaction details' using errcode = '22023';
    end if;
    if proposed.effective_on is null or proposed.effective_on < workspace.opening_date then
      raise exception 'Invalid transaction date' using errcode = 'P5003';
    end if;
  end if;

  if operation = 'create' and previous.id is not null then
    if previous.voided_at is null and previous.obligation_id is null and previous.goal_id is null
      and (previous.kind, previous.amount_baisa, previous.effective_on, previous.description, previous.notes,
        previous.source_account_id, previous.destination_account_id, previous.category_id)
      is not distinct from (proposed.kind, proposed.amount_baisa, proposed.effective_on, proposed.description, proposed.notes,
        proposed.source_account_id, proposed.destination_account_id, proposed.category_id) then
      return previous.id;
    end if;
    raise exception 'Transaction identifier already used' using errcode = 'PT409';
  end if;
  if operation <> 'create' and (previous.id is null or previous.voided_at is not null
    or previous.kind not in ('income', 'expense', 'transfer')
    or previous.obligation_id is not null or previous.goal_id is not null) then
    raise exception 'Transaction unavailable' using errcode = 'PT404';
  end if;
  perform finance_private.require_workspace_version(expected_version, workspace.data_version);

  if proposed.category_id is not null then
    select c.* into matching_category from finance_private.categories c
    where c.user_id = owner_id and c.id = proposed.category_id;
    if matching_category.id is null or matching_category.kind <> proposed.kind
      or (matching_category.is_archived and matching_category.id is distinct from previous.category_id) then
      raise exception 'Choose a matching active category' using errcode = 'P5005';
    end if;
  end if;

  for affected in
    select picked.account_id, a.opening_date, a.deactivated_on
    from (select distinct unnest(array[proposed.source_account_id, proposed.destination_account_id]) as account_id) picked
    left join finance_private.financial_accounts a on a.user_id = owner_id and a.id = picked.account_id
    where picked.account_id is not null
  loop
    if affected.opening_date is null then
      raise exception 'Account unavailable' using errcode = 'PT404';
    end if;
    if proposed.effective_on < affected.opening_date then
      raise exception 'Invalid transaction date' using errcode = 'P5003';
    end if;
    if affected.deactivated_on is not null and (
      proposed.effective_on > affected.deactivated_on
      or not coalesce(affected.account_id in (previous.source_account_id, previous.destination_account_id), false)
    ) then
      raise exception 'Account is inactive' using errcode = 'P5006';
    end if;
  end loop;

  if operation in ('edit', 'void') then
    insert into finance_private.transaction_revisions (user_id, transaction_id, action, previous_values)
    values (owner_id, previous.id, operation,
      (to_jsonb(previous) - 'user_id') || jsonb_build_object('amount_baisa', previous.amount_baisa::text));
  end if;

  case operation
    when 'create' then
      insert into finance_private.financial_transactions (id, user_id, kind, amount_baisa, effective_on, description,
        notes, source_account_id, destination_account_id, category_id)
      values (transaction_key, owner_id, proposed.kind, proposed.amount_baisa, proposed.effective_on, proposed.description,
        proposed.notes, proposed.source_account_id, proposed.destination_account_id, proposed.category_id);
    when 'edit' then
      update finance_private.financial_transactions
      set kind = proposed.kind, amount_baisa = proposed.amount_baisa, effective_on = proposed.effective_on,
        description = proposed.description, notes = proposed.notes, source_account_id = proposed.source_account_id,
        destination_account_id = proposed.destination_account_id, category_id = proposed.category_id
      where user_id = owner_id and id = transaction_key;
    when 'void' then
      update finance_private.financial_transactions set voided_at = statement_timestamp()
      where user_id = owner_id and id = transaction_key;
  end case;

  for affected in
    select changes.account_id, min(changes.effective_on) as first_on
    from (values
      (previous.source_account_id, previous.effective_on), (previous.destination_account_id, previous.effective_on),
      (proposed.source_account_id, proposed.effective_on), (proposed.destination_account_id, proposed.effective_on)
    ) changes(account_id, effective_on)
    where changes.account_id is not null
    group by changes.account_id
  loop
    perform finance_private.validate_account_history(affected.account_id, affected.first_on);
  end loop;

  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return transaction_key;
end;
$$;

create function public.get_core_workspace(view_name text, record_id uuid default null, page_offset integer default 0)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  workspace finance_private.profiles;
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  account_data jsonb := '[]'::jsonb;
  category_data jsonb := '[]'::jsonb;
  transaction_data jsonb := '[]'::jsonb;
  more_transactions boolean := false;
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select p.* into workspace from finance_private.profiles p where p.user_id = owner_id;
  if workspace.opening_date is null then
    raise exception 'Complete workspace setup' using errcode = 'P5002';
  end if;
  if view_name is null or view_name not in ('accounts', 'account', 'categories', 'transactions', 'transaction')
    or page_offset is null or page_offset < 0 then
    raise exception 'Invalid workspace read' using errcode = '22023';
  end if;

  if view_name in ('accounts', 'account', 'transaction') then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'name', a.name, 'account_type', a.account_type,
      'opening_date', a.opening_date, 'opening_baisa', a.opening_amount_baisa::text,
      'current_baisa', coalesce((select b.closing_baisa::text
        from finance_private.account_closing_balances(a.id) b
        where b.effective_on <= today order by b.effective_on desc limit 1), '0'),
      'created_at', a.created_at, 'deactivated_on', a.deactivated_on
    ) order by a.deactivated_on nulls first, a.name, a.id), '[]'::jsonb)
    into account_data from finance_private.financial_accounts a
    where a.user_id = owner_id and (view_name <> 'account' or a.id = record_id);
  end if;

  if view_name in ('categories', 'transaction') then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'name', c.name, 'kind', c.kind, 'is_archived', c.is_archived
    ) order by c.is_archived, c.name, c.id), '[]'::jsonb)
    into category_data from finance_private.categories c where c.user_id = owner_id;
  end if;

  if view_name in ('account', 'transactions', 'transaction') then
    with items as (
      select t.*, s.name as source_name, d.name as destination_name, c.name as category_name
      from finance_private.financial_transactions t
      left join finance_private.financial_accounts s on s.user_id = t.user_id and s.id = t.source_account_id
      left join finance_private.financial_accounts d on d.user_id = t.user_id and d.id = t.destination_account_id
      left join finance_private.categories c on c.user_id = t.user_id and c.id = t.category_id
      where t.user_id = owner_id
        and (view_name <> 'transaction' or t.id = record_id)
        and (view_name <> 'account' or record_id in (t.source_account_id, t.destination_account_id))
      order by t.effective_on desc, t.id desc
      limit 51 offset page_offset
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', items.id, 'kind', items.kind, 'amount_baisa', items.amount_baisa::text,
      'effective_on', items.effective_on, 'description', items.description, 'notes', items.notes,
      'source_account_id', items.source_account_id, 'destination_account_id', items.destination_account_id,
      'source_name', items.source_name, 'destination_name', items.destination_name,
      'category_id', items.category_id, 'category_name', items.category_name,
      'is_voided', items.voided_at is not null
    ) order by items.effective_on desc, items.id desc), '[]'::jsonb), count(*) > 50
    into transaction_data, more_transactions from items;
  end if;

  return jsonb_build_object(
    'opening_date', workspace.opening_date, 'data_version', workspace.data_version::text, 'today', today,
    'accounts', account_data, 'categories', category_data,
    'transactions', case when more_transactions then transaction_data - 50 else transaction_data end,
    'has_more', more_transactions
  );
end;
$$;

revoke all on function finance_private.account_closing_balances(uuid), finance_private.validate_account_history(uuid, date),
  finance_private.lock_core_workspace(), finance_private.require_workspace_version(text, bigint)
  from public, anon, authenticated, service_role;
grant execute on function finance_private.account_closing_balances(uuid), finance_private.validate_account_history(uuid, date),
  finance_private.lock_core_workspace(), finance_private.require_workspace_version(text, bigint) to authenticated;

revoke all on function public.get_core_workspace(text, uuid, integer), public.save_core_account(text, uuid, jsonb, text),
  public.save_core_category(text, uuid, jsonb, text), public.save_core_transaction(text, uuid, jsonb, text)
  from public, anon, authenticated, service_role;
grant execute on function public.get_core_workspace(text, uuid, integer), public.save_core_account(text, uuid, jsonb, text),
  public.save_core_category(text, uuid, jsonb, text), public.save_core_transaction(text, uuid, jsonb, text) to authenticated;

-- The setup review stays anchored to the workspace opening date.
create or replace function public.get_workspace_setup(include_records boolean default false)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  workspace_date date;
  workspace_version bigint;
  setup_state jsonb;
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;

  select opening_date, data_version into strict workspace_date, workspace_version
    from finance_private.profiles where user_id = owner_id;
  setup_state := jsonb_build_object('opening_date', workspace_date, 'data_version', workspace_version::text);

  if workspace_date is null or include_records is not true then
    return setup_state;
  end if;

  return setup_state || (
    with accounts as (
      select id, name, account_type, opening_amount_baisa as amount
      from finance_private.financial_accounts where user_id = owner_id and opening_date = workspace_date
    ), obligations as (
      select id, counterparty, kind, account_id, opening_outstanding_baisa as amount,
        original_amount_baisa, original_on, due_on, notes
      from finance_private.obligations where user_id = owner_id
    ), savings as (
      select id, name, starting_allocation_baisa as amount, target_baisa, target_on
      from finance_private.savings_goals where user_id = owner_id
    ), totals as (
      select
        coalesce((select sum(amount) from accounts), 0) as cash,
        coalesce((select sum(amount) from obligations where kind = 'receivable'), 0) as receivables,
        coalesce((select sum(amount) from obligations where kind = 'entrusted'), 0) as entrusted,
        coalesce((select sum(amount) from obligations where kind = 'payable'), 0) as payables,
        coalesce((select sum(amount) from savings), 0) as allocated
    )
    select jsonb_build_object(
      'accounts', coalesce((select jsonb_agg(jsonb_build_object(
        'id', id, 'name', name, 'account_type', account_type, 'amount_baisa', amount::text
      ) order by name, id) from accounts), '[]'::jsonb),
      'categories', coalesce((select jsonb_agg(jsonb_build_object('name', name, 'kind', kind) order by kind, name)
        from finance_private.categories where user_id = owner_id and not is_archived), '[]'::jsonb),
      'obligations', coalesce((select jsonb_agg(jsonb_build_object(
        'id', id, 'counterparty', counterparty, 'kind', kind, 'account_id', account_id, 'amount_baisa', amount::text,
        'original_amount_baisa', original_amount_baisa::text, 'original_on', original_on, 'due_on', due_on, 'notes', notes
      ) order by kind, counterparty, id) from obligations), '[]'::jsonb),
      'savings', coalesce((select jsonb_agg(jsonb_build_object(
        'id', id, 'name', name, 'amount_baisa', amount::text, 'target_baisa', target_baisa::text, 'target_on', target_on
      ) order by name, id) from savings), '[]'::jsonb),
      'totals', jsonb_build_object(
        'cash', cash::text, 'receivables', receivables::text, 'entrusted', entrusted::text,
        'payables', payables::text, 'allocated', allocated::text,
        'assets', (cash + receivables)::text,
        'net', (cash + receivables - entrusted - payables)::text,
        'available', greatest(0, cash - entrusted - payables - allocated)::text
      )
    )
    from totals
  );
end;
$$;
