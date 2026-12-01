create table finance_private.budgets (
  user_id uuid not null references finance_private.profiles (user_id),
  month_start date not null check (isfinite(month_start) and extract(day from month_start) = 1),
  overall_limit_baisa bigint check (overall_limit_baisa >= 0),
  primary key (user_id, month_start)
);

create table finance_private.budget_category_limits (
  user_id uuid not null,
  month_start date not null,
  category_id uuid not null,
  limit_baisa bigint not null check (limit_baisa >= 0),
  primary key (user_id, month_start, category_id),
  foreign key (user_id, month_start) references finance_private.budgets (user_id, month_start),
  foreign key (user_id, category_id) references finance_private.categories (user_id, id)
);

create index budget_category_limits_category_idx on finance_private.budget_category_limits (user_id, category_id);
create index transactions_budget_expenses_idx
  on finance_private.financial_transactions (user_id, effective_on, category_id)
  where kind = 'expense' and voided_at is null;

alter table finance_private.budgets enable row level security;
alter table finance_private.budget_category_limits enable row level security;
revoke all on finance_private.budgets, finance_private.budget_category_limits from public, anon, authenticated, service_role;
grant select, insert on finance_private.budgets to authenticated;
grant update (overall_limit_baisa) on finance_private.budgets to authenticated;
grant select, insert, delete on finance_private.budget_category_limits to authenticated;
grant update (limit_baisa) on finance_private.budget_category_limits to authenticated;

create policy budgets_access_own on finance_private.budgets to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));
create policy budget_category_limits_access_own on finance_private.budget_category_limits to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));

-- Null marks a baseline saved during setup. Every later goal starts at zero,
-- even when it is created with a start date equal to the workspace opening date.
alter table finance_private.savings_goals add column started_on date,
  add constraint savings_goal_opening_baseline check (
    started_on is null or (isfinite(started_on) and starting_allocation_baisa = 0)
  );

grant select (started_on), insert (id, started_on),
  update (name, target_baisa, target_on, starting_allocation_baisa, is_archived)
  on finance_private.savings_goals to authenticated;
create policy savings_update_own on finance_private.savings_goals for update to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));

alter table finance_private.financial_transactions
  drop constraint financial_transaction_shape,
  add constraint financial_transaction_shape check (
    (goal_id is null and (
      (kind = 'income' and source_account_id is null and destination_account_id is not null
        and category_id is not null and obligation_id is null)
      or (kind = 'expense' and source_account_id is not null and destination_account_id is null
        and category_id is not null and obligation_id is null)
      or (kind = 'transfer' and source_account_id is not null and destination_account_id is not null
        and source_account_id <> destination_account_id and category_id is null)
      or (kind in ('entrusted_initial', 'entrusted_top_up', 'principal_collected', 'principal_borrowed')
        and source_account_id is null and destination_account_id is not null
        and category_id is null and obligation_id is not null)
      or (kind in ('entrusted_use', 'entrusted_return', 'principal_lent', 'principal_repaid')
        and source_account_id is not null and destination_account_id is null
        and category_id is null and obligation_id is not null)
    ))
    or (kind in ('savings_allocate', 'savings_release') and goal_id is not null
      and source_account_id is null and destination_account_id is null
      and category_id is null and obligation_id is null)
  );
grant select (goal_id), insert (goal_id) on finance_private.financial_transactions to authenticated;
create index transactions_savings_goal_date_idx
  on finance_private.financial_transactions (user_id, goal_id, effective_on desc, id desc)
  where goal_id is not null;

create function public.get_budget_workspace(
  month_key date default null, category_key uuid default null, page_offset integer default 0
)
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
  selected_month date := coalesce(month_key, date_trunc('month', today::timestamp)::date);
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select p.* into workspace from finance_private.profiles p where p.user_id = owner_id;
  if workspace.opening_date is null then
    raise exception 'Complete workspace setup' using errcode = 'P5002';
  end if;
  if not isfinite(selected_month) or extract(day from selected_month) <> 1
    or page_offset is null or page_offset < 0 then
    raise exception 'Invalid budget month or page' using errcode = '22023';
  end if;
  if category_key is not null and not exists (
    select 1 from finance_private.categories c where c.user_id = owner_id and c.id = category_key and c.kind = 'expense'
  ) then
    raise exception 'Expense category unavailable' using errcode = 'PT404';
  end if;

  return (
    with expenses as (
      select t.id, t.category_id, t.amount_baisa, t.description, t.effective_on
      from finance_private.financial_transactions t
      where t.user_id = owner_id and t.kind = 'expense' and t.voided_at is null
        and t.effective_on >= selected_month and t.effective_on < selected_month + interval '1 month'
        and t.effective_on <= today
    ), spending as (
      select e.category_id, sum(e.amount_baisa) as spent from expenses e group by e.category_id
    ), overall as (
      select (select b.overall_limit_baisa from finance_private.budgets b
        where b.user_id = owner_id and b.month_start = selected_month) as cap,
        coalesce((select sum(s.spent) from spending s), 0) as spent
    ), categories as (
      select c.id, c.name, c.is_archived, l.limit_baisa as cap, coalesce(s.spent, 0) as spent
      from finance_private.categories c
      left join spending s on s.category_id = c.id
      left join finance_private.budget_category_limits l on l.user_id = c.user_id and l.category_id = c.id
        and l.month_start = selected_month
      where c.user_id = owner_id and c.kind = 'expense'
        and (not c.is_archived or l.limit_baisa is not null or s.spent is not null or c.id = category_key)
    ), history as (
      select e.*, c.name as category_name from expenses e join categories c on c.id = e.category_id
      where category_key is null or e.category_id = category_key
      order by e.effective_on desc, e.id desc limit 51 offset page_offset
    ), history_page as (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', h.id, 'amount_baisa', h.amount_baisa::text, 'description', h.description,
        'effective_on', h.effective_on, 'category_name', h.category_name
      ) order by h.effective_on desc, h.id desc), '[]'::jsonb) as items, count(*) > 50 as has_more from history h
    )
    select jsonb_build_object(
      'month_start', selected_month, 'today', today, 'data_version', workspace.data_version::text,
      'overall', jsonb_build_object('limit_baisa', o.cap::text, 'spent_baisa', o.spent::text,
        'remaining_baisa', (o.cap - o.spent)::text),
      'categories', coalesce((select jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'is_archived', c.is_archived,
        'limit_baisa', c.cap::text, 'spent_baisa', c.spent::text, 'remaining_baisa', (c.cap - c.spent)::text
      ) order by c.is_archived, c.name, c.id) from categories c), '[]'::jsonb),
      'expenses', case when h.has_more then h.items - 50 else h.items end, 'has_more', h.has_more
    ) from overall o cross join history_page h
  );
end;
$$;

create function public.save_budget_limit(month_key date, category_key uuid, amount_baisa text, expected_version text)
returns date
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  cap bigint := finance_private.setup_baisa(to_jsonb(amount_baisa));
  previous_cap bigint;
  category finance_private.categories;
begin
  if month_key is null or not isfinite(month_key) or extract(day from month_key) <> 1 then
    raise exception 'Invalid budget month' using errcode = '22023';
  end if;
  if category_key is null then
    select b.overall_limit_baisa into previous_cap from finance_private.budgets b
    where b.user_id = owner_id and b.month_start = month_key;
  else
    select c.* into category from finance_private.categories c
    where c.user_id = owner_id and c.id = category_key and c.kind = 'expense';
    if category.id is null then
      raise exception 'Expense category unavailable' using errcode = 'PT404';
    end if;
    select l.limit_baisa into previous_cap from finance_private.budget_category_limits l
    where l.user_id = owner_id and l.month_start = month_key and l.category_id = category_key;
    if category.is_archived and previous_cap is null and cap is not null then
      raise exception 'Archived category cannot receive a new limit' using errcode = 'P5005';
    end if;
  end if;
  if previous_cap is not distinct from cap then return month_key; end if;
  perform finance_private.require_workspace_version(expected_version, workspace.data_version);

  if category_key is null then
    insert into finance_private.budgets (user_id, month_start, overall_limit_baisa)
    values (owner_id, month_key, cap)
    on conflict (user_id, month_start) do update set overall_limit_baisa = excluded.overall_limit_baisa;
  elsif cap is null then
    delete from finance_private.budget_category_limits l
    where l.user_id = owner_id and l.month_start = month_key and l.category_id = category_key;
  else
    insert into finance_private.budgets (user_id, month_start) values (owner_id, month_key)
    on conflict (user_id, month_start) do nothing;
    insert into finance_private.budget_category_limits (user_id, month_start, category_id, limit_baisa)
    values (owner_id, month_key, category_key, cap)
    on conflict (user_id, month_start, category_id) do update set limit_baisa = excluded.limit_baisa;
  end if;
  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return month_key;
end;
$$;

create function finance_private.savings_closing_balances(goal_key uuid)
returns table (effective_on date, closing_baisa numeric)
language sql
stable
security invoker
set search_path = ''
as $$
  with owned as (
    select g.id, g.user_id, coalesce(g.started_on, p.opening_date) as starts_on, g.starting_allocation_baisa
    from finance_private.savings_goals g
    join finance_private.profiles p on p.user_id = g.user_id
    where g.user_id = auth.uid() and g.id = goal_key
  ), movements as (
    select g.starts_on as effective_on, g.starting_allocation_baisa::numeric as delta from owned g
    union all
    select t.effective_on, case when t.kind = 'savings_allocate' then t.amount_baisa::numeric
      else -t.amount_baisa::numeric end
    from owned g join finance_private.financial_transactions t on t.user_id = g.user_id and t.goal_id = g.id
    where t.voided_at is null and t.effective_on >= g.starts_on
  ), daily as (
    select m.effective_on, sum(m.delta) as delta from movements m group by m.effective_on
  )
  select d.effective_on, sum(d.delta) over (order by d.effective_on) from daily d;
$$;

create function finance_private.savings_reserved(goal_key uuid, as_of date)
returns numeric
language sql
stable
security invoker
set search_path = ''
as $$
  select coalesce((select b.closing_baisa from finance_private.savings_closing_balances(goal_key) b
    where b.effective_on <= as_of order by b.effective_on desc limit 1), 0);
$$;

create function finance_private.validate_savings_history(goal_key uuid, from_on date, today date)
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  invalid_on date;
  goal finance_private.savings_goals;
begin
  select g.* into strict goal from finance_private.savings_goals g where g.user_id = auth.uid() and g.id = goal_key;
  select min(b.effective_on) into invalid_on from finance_private.savings_closing_balances(goal_key) b
  where b.effective_on >= from_on and b.closing_baisa < 0;
  if invalid_on is not null then
    raise exception 'Savings release exceeds the reserved amount' using errcode = 'P8001',
      detail = jsonb_build_object('date', invalid_on)::text;
  end if;
  if goal.is_archived and (finance_private.savings_reserved(goal_key, today) <> 0 or exists (
    select 1 from finance_private.financial_transactions t
    where t.user_id = goal.user_id and t.goal_id = goal.id and t.voided_at is null and t.effective_on > today
  )) then
    raise exception 'Archived goals must have zero reserves and no future movements' using errcode = 'P8002';
  end if;
end;
$$;

create or replace function finance_private.current_financial_position(as_of date, accounts jsonb)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with owned_obligations as (
    select o.id, o.kind from finance_private.obligations o where o.user_id = auth.uid()
  ), outstanding as (
    select o.kind, coalesce(b.closing_baisa, 0) as balance
    from owned_obligations o
    left join lateral (
      select c.closing_baisa from finance_private.principal_closing_balances(o.id) c
      where c.effective_on <= as_of order by c.effective_on desc limit 1
    ) b on true
    where o.kind in ('receivable', 'payable')
    union all
    select o.kind, coalesce(b.closing_baisa, 0)
    from owned_obligations o
    left join lateral (
      select c.closing_baisa from finance_private.entrusted_closing_balances(o.id) c
      where c.effective_on <= as_of order by c.effective_on desc limit 1
    ) b on true
    where o.kind = 'entrusted'
  ), totals as (
    select
      case when accounts is null then coalesce((
        select sum(b.closing_baisa) from finance_private.financial_accounts a
        cross join lateral (
          select c.closing_baisa from finance_private.account_closing_balances(a.id) c
          where c.effective_on <= as_of order by c.effective_on desc limit 1
        ) b where a.user_id = auth.uid()
      ), 0) else coalesce((
        select sum((a ->> 'current_baisa')::numeric) from jsonb_array_elements(accounts) a
      ), 0) end as cash,
      coalesce(sum(balance) filter (where kind = 'receivable'), 0) as receivables,
      coalesce(sum(balance) filter (where kind = 'payable'), 0) as payables,
      coalesce(sum(balance) filter (where kind = 'entrusted'), 0) as entrusted,
      -- An archived goal can have historical reserves. It must be zero today.
      coalesce((select sum(finance_private.savings_reserved(s.id, as_of)) from finance_private.savings_goals s
        where s.user_id = auth.uid()), 0) as allocated
    from outstanding
  )
  select jsonb_build_object(
    'cash_baisa', cash::text, 'receivables_baisa', receivables::text, 'payables_baisa', payables::text,
    'entrusted_baisa', entrusted::text, 'allocated_baisa', allocated::text,
    'assets_baisa', (cash + receivables)::text,
    'net_baisa', (cash + receivables - entrusted - payables)::text,
    'available_baisa', greatest(cash - entrusted - payables - allocated, 0)::text
  ) from totals;
$$;

create function finance_private.validate_savings_capacity(previous_on date, previous_pressure numeric,
  proposed_on date, proposed_pressure numeric)
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  allocation_on date;
  totals jsonb;
begin
  -- Check allocation dates where the change reserves more, or a historical
  -- correction reduces eligible cash. Ordinary new spending remains permitted.
  for allocation_on in
    select distinct t.effective_on from finance_private.financial_transactions t
    where t.user_id = auth.uid() and t.kind = 'savings_allocate' and t.voided_at is null
      and t.effective_on >= least(previous_on, proposed_on)
      and (case when t.effective_on >= proposed_on then proposed_pressure else 0 end)
        > (case when t.effective_on >= previous_on then previous_pressure else 0 end)
    order by t.effective_on
  loop
    totals := finance_private.current_financial_position(allocation_on, null);
    if (totals ->> 'allocated_baisa')::numeric > greatest((totals ->> 'cash_baisa')::numeric
      - (totals ->> 'entrusted_baisa')::numeric - (totals ->> 'payables_baisa')::numeric, 0) then
      raise exception 'Allocation exceeds available personal funds' using errcode = 'P8003',
        detail = jsonb_build_object('date', allocation_on)::text;
    end if;
  end loop;
end;
$$;

create function public.save_savings_goal(operation text, goal_key uuid, payload jsonb, expected_version text)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  goal finance_private.savings_goals;
  goal_name text;
  target bigint;
  target_date date;
  start_date date;
  opening_amount bigint;
  opening_totals jsonb;
begin
  if operation is null or operation not in ('create', 'details', 'opening', 'archive') or goal_key is null
    or jsonb_typeof(payload) is distinct from 'object' or payload ? 'user_id' then
    raise exception 'Invalid savings goal operation' using errcode = '22023';
  end if;
  select g.* into goal from finance_private.savings_goals g where g.user_id = owner_id and g.id = goal_key;
  if operation in ('create', 'details') then
    goal_name := finance_private.setup_text(payload -> 'name');
    target := finance_private.setup_baisa(nullif(payload -> 'target_baisa', 'null'::jsonb));
    target_date := finance_private.setup_date(nullif(payload -> 'target_on', 'null'::jsonb));
    if goal_name is null or target <= 0 then
      raise exception 'Invalid savings goal details' using errcode = '22023';
    end if;
  end if;
  if operation = 'create' then
    start_date := finance_private.setup_date(payload -> 'started_on');
    if start_date is null or start_date < workspace.opening_date or start_date > today then
      raise exception 'Invalid savings goal start date' using errcode = 'P8004';
    end if;
    if payload ?| array['amount_baisa', 'starting_allocation_baisa'] then
      raise exception 'A new goal starts with zero reserves' using errcode = '22023';
    end if;
    if goal.id is not null then
      if (goal.name, goal.target_baisa, goal.target_on, goal.started_on, goal.is_archived)
        is not distinct from (goal_name, target, target_date, start_date, false) then return goal_key; end if;
      raise exception 'Savings goal identifier already used' using errcode = 'PT409';
    end if;
  elsif goal.id is null or (operation = 'opening' and goal.started_on is not null) then
    raise exception 'Savings goal unavailable' using errcode = 'PT404';
  elsif operation = 'archive' and goal.is_archived then
    return goal_key;
  end if;
  perform finance_private.require_workspace_version(expected_version, workspace.data_version);

  case operation
    when 'create' then
      insert into finance_private.savings_goals (id, user_id, name, target_baisa, target_on, started_on, starting_allocation_baisa)
      values (goal_key, owner_id, goal_name, target, target_date, start_date, 0);
    when 'details' then
      update finance_private.savings_goals set name = goal_name, target_baisa = target, target_on = target_date
      where user_id = owner_id and id = goal_key;
    when 'opening' then
      opening_amount := finance_private.setup_baisa(payload -> 'amount_baisa');
      if opening_amount is null then
        raise exception 'Opening reservation required' using errcode = '22023';
      end if;
      update finance_private.savings_goals set starting_allocation_baisa = opening_amount
      where user_id = owner_id and id = goal_key;
      opening_totals := public.get_workspace_setup(true) -> 'totals';
      if (opening_totals ->> 'allocated')::numeric > greatest((opening_totals ->> 'cash')::numeric
        - (opening_totals ->> 'entrusted')::numeric - (opening_totals ->> 'payables')::numeric, 0) then
        raise exception 'Opening allocations exceed available funds' using errcode = 'P5004';
      end if;
      perform finance_private.validate_savings_history(goal_key, workspace.opening_date, today);
      perform finance_private.validate_savings_capacity(workspace.opening_date, goal.starting_allocation_baisa,
        workspace.opening_date, opening_amount);
    when 'archive' then
      update finance_private.savings_goals set is_archived = true where user_id = owner_id and id = goal_key;
      perform finance_private.validate_savings_history(goal_key, today, today);
  end case;
  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return goal_key;
end;
$$;

create function public.save_savings_movement(
  operation text, goal_key uuid, transaction_key uuid, payload jsonb, expected_version text
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  goal finance_private.savings_goals;
  previous finance_private.financial_transactions;
  proposed finance_private.financial_transactions;
  previous_delta numeric;
  proposed_delta numeric;
begin
  if operation is null or operation not in ('create', 'edit', 'void') or goal_key is null or transaction_key is null
    or jsonb_typeof(payload) is distinct from 'object'
    or payload ?| array['user_id', 'goal_id', 'category_id', 'obligation_id', 'source_account_id', 'destination_account_id'] then
    raise exception 'Invalid savings movement' using errcode = '22023';
  end if;
  select g.* into goal from finance_private.savings_goals g where g.user_id = owner_id and g.id = goal_key;
  if goal.id is null then raise exception 'Savings goal unavailable' using errcode = 'PT404'; end if;
  select t.* into previous from finance_private.financial_transactions t where t.user_id = owner_id and t.id = transaction_key;

  if operation <> 'void' then
    proposed.kind := payload ->> 'kind';
    proposed.amount_baisa := finance_private.setup_baisa(payload -> 'amount_baisa');
    proposed.effective_on := finance_private.setup_date(payload -> 'effective_on');
    proposed.description := finance_private.setup_text(payload -> 'description');
    proposed.notes := finance_private.setup_text(nullif(payload -> 'notes', 'null'::jsonb));
    if proposed.kind is null or proposed.kind not in ('savings_allocate', 'savings_release')
      or proposed.amount_baisa is null or proposed.amount_baisa <= 0 or proposed.description is null then
      raise exception 'Invalid savings movement' using errcode = '22023';
    end if;
    if proposed.effective_on is null or proposed.effective_on < coalesce(goal.started_on, workspace.opening_date) then
      raise exception 'Movement precedes the goal start date' using errcode = 'P8004';
    end if;
  end if;
  if operation = 'create' and previous.id is not null then
    if previous.voided_at is null and previous.goal_id = goal_key
      and (previous.kind, previous.amount_baisa, previous.effective_on, previous.description, previous.notes)
        is not distinct from (proposed.kind, proposed.amount_baisa, proposed.effective_on, proposed.description, proposed.notes)
    then return goal_key; end if;
    raise exception 'Transaction identifier already used' using errcode = 'PT409';
  end if;
  if operation <> 'create' and (previous.id is null or previous.voided_at is not null
    or previous.goal_id is distinct from goal_key) then
    raise exception 'Savings movement unavailable' using errcode = 'PT404';
  end if;
  if operation = 'edit' and proposed.kind <> previous.kind then
    raise exception 'An edit cannot change the reservation movement type' using errcode = '22023';
  end if;
  if operation = 'create' and goal.is_archived then
    raise exception 'New movements require an active goal' using errcode = 'P8002';
  end if;
  perform finance_private.require_workspace_version(expected_version, workspace.data_version);

  if operation in ('edit', 'void') then
    insert into finance_private.transaction_revisions (user_id, transaction_id, action, previous_values)
    values (owner_id, previous.id, operation, (to_jsonb(previous) - 'user_id')
      || jsonb_build_object('amount_baisa', previous.amount_baisa::text));
  end if;
  case operation
    when 'create' then
      insert into finance_private.financial_transactions (id, user_id, goal_id, kind, amount_baisa, effective_on, description, notes)
      values (transaction_key, owner_id, goal_key, proposed.kind, proposed.amount_baisa,
        proposed.effective_on, proposed.description, proposed.notes);
    when 'edit' then
      update finance_private.financial_transactions
      set amount_baisa = proposed.amount_baisa, effective_on = proposed.effective_on,
        description = proposed.description, notes = proposed.notes
      where user_id = owner_id and id = transaction_key;
    when 'void' then
      update finance_private.financial_transactions set voided_at = statement_timestamp()
      where user_id = owner_id and id = transaction_key;
  end case;
  perform finance_private.validate_savings_history(goal_key, least(previous.effective_on, proposed.effective_on), today);
  previous_delta := case previous.kind when 'savings_allocate' then previous.amount_baisa::numeric
    when 'savings_release' then -previous.amount_baisa::numeric else 0 end;
  proposed_delta := case proposed.kind when 'savings_allocate' then proposed.amount_baisa::numeric
    when 'savings_release' then -proposed.amount_baisa::numeric else 0 end;
  perform finance_private.validate_savings_capacity(previous.effective_on, previous_delta,
    proposed.effective_on, proposed_delta);
  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return goal_key;
end;
$$;

create or replace function public.get_core_workspace(view_name text, record_id uuid default null, page_offset integer default 0)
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
  if view_name is null or view_name not in ('accounts', 'account', 'categories', 'transactions', 'transaction', 'entrusted', 'receivable', 'payable', 'savings')
    or page_offset is null or page_offset < 0 then
    raise exception 'Invalid workspace read' using errcode = '22023';
  end if;

  if view_name in ('accounts', 'account', 'transaction', 'entrusted', 'receivable', 'payable') then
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

  if view_name in ('account', 'transactions', 'transaction', 'entrusted', 'receivable', 'payable', 'savings') then
    with items as (
      select t.*, s.name as source_name, d.name as destination_name, c.name as category_name, o.counterparty as obligation_owner,
        g.name as goal_name
      from finance_private.financial_transactions t
      left join finance_private.financial_accounts s on s.user_id = t.user_id and s.id = t.source_account_id
      left join finance_private.financial_accounts d on d.user_id = t.user_id and d.id = t.destination_account_id
      left join finance_private.categories c on c.user_id = t.user_id and c.id = t.category_id
      left join finance_private.obligations o on o.user_id = t.user_id and o.id = t.obligation_id
      left join finance_private.savings_goals g on g.user_id = t.user_id and g.id = t.goal_id
      where t.user_id = owner_id
        and (view_name <> 'savings' or t.goal_id = record_id)
        and (view_name not in ('entrusted', 'receivable', 'payable')
          or (t.obligation_id = record_id and o.kind = view_name))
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
      'obligation_id', items.obligation_id, 'obligation_owner', items.obligation_owner,
      'goal_id', items.goal_id, 'goal_name', items.goal_name, 'is_voided', items.voided_at is not null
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
      from finance_private.obligations where user_id = owner_id and opening_outstanding_baisa is not null
    ), savings as (
      select id, name, starting_allocation_baisa as amount, target_baisa, target_on
      from finance_private.savings_goals where user_id = owner_id and started_on is null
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

create function public.get_savings_workspace(goal_key uuid default null, page_offset integer default 0)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  data jsonb := public.get_core_workspace('savings', goal_key, page_offset);
  today date := (data ->> 'today')::date;
  workspace_date date := (data ->> 'opening_date')::date;
begin
  return data || finance_private.current_financial_position(today, null) || (
    select jsonb_build_object('goals', coalesce(jsonb_agg(jsonb_build_object(
      'id', g.id, 'name', g.name, 'target_baisa', g.target_baisa::text, 'target_on', g.target_on,
      'opening_baisa', case when g.started_on is null then g.starting_allocation_baisa::text end,
      'starts_on', coalesce(g.started_on, workspace_date), 'is_archived', g.is_archived,
      'reserved_baisa', finance_private.savings_reserved(g.id, today)::text
    ) order by g.is_archived, g.name, g.id), '[]'::jsonb))
    from finance_private.savings_goals g
    where g.user_id = auth.uid() and (goal_key is null or g.id = goal_key)
  );
end;
$$;

revoke all on function
  finance_private.savings_closing_balances(uuid),
  finance_private.savings_reserved(uuid, date),
  finance_private.validate_savings_history(uuid, date, date),
  finance_private.validate_savings_capacity(date, numeric, date, numeric),
  public.get_budget_workspace(date, uuid, integer),
  public.save_budget_limit(date, uuid, text, text),
  public.get_savings_workspace(uuid, integer),
  public.save_savings_goal(text, uuid, jsonb, text),
  public.save_savings_movement(text, uuid, uuid, jsonb, text)
from public, anon, authenticated, service_role;
grant execute on function
  finance_private.savings_closing_balances(uuid),
  finance_private.savings_reserved(uuid, date),
  finance_private.validate_savings_history(uuid, date, date),
  finance_private.validate_savings_capacity(date, numeric, date, numeric),
  public.get_budget_workspace(date, uuid, integer),
  public.save_budget_limit(date, uuid, text, text),
  public.get_savings_workspace(uuid, integer),
  public.save_savings_goal(text, uuid, jsonb, text),
  public.save_savings_movement(text, uuid, uuid, jsonb, text)
to authenticated;

-- Corrections that reduce eligible cash must also preserve later allocations.
create or replace function public.save_core_account(operation text, account_id uuid, payload jsonb, expected_version text)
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
        from finance_private.savings_goals s where s.user_id = owner_id and s.started_on is null;
        if allocations > greatest(available_at_opening, 0) then
          raise exception 'Opening allocations exceed available funds' using errcode = 'P5004';
        end if;
      end if;
      perform finance_private.validate_savings_capacity(account.opening_date, -account.opening_amount_baisa::numeric,
        account.opening_date, -opening_amount::numeric);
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

create or replace function public.save_core_transaction(operation text, transaction_key uuid, payload jsonb, expected_version text)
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

  if operation in ('edit', 'void') then
    perform finance_private.validate_savings_capacity(previous.effective_on,
      case previous.kind when 'income' then -previous.amount_baisa::numeric
        when 'expense' then previous.amount_baisa::numeric else 0 end,
      proposed.effective_on, case proposed.kind when 'income' then -proposed.amount_baisa::numeric
        when 'expense' then proposed.amount_baisa::numeric else 0 end);
  end if;
  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return transaction_key;
end;
$$;

create or replace function public.save_entrusted_movement(
  operation text, arrangement_key uuid, transaction_key uuid, payload jsonb, expected_version text
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  arrangement finance_private.obligations;
  previous finance_private.financial_transactions;
  proposed finance_private.financial_transactions;
  owner_name text;
  opening_amount bigint;
  opening_totals jsonb;
  affected record;
begin
  if arrangement_key is null or operation is null or operation not in ('create', 'edit', 'void', 'opening')
    or (operation = 'opening') <> (transaction_key is null) or jsonb_typeof(payload) is distinct from 'object' then
    raise exception 'Invalid entrusted operation' using errcode = '22023';
  end if;
  select o.* into arrangement from finance_private.obligations o
  where o.user_id = owner_id and o.id = arrangement_key and o.kind = 'entrusted';

  if operation = 'opening' then
    if arrangement.opening_outstanding_baisa is null then
      raise exception 'Opening arrangement unavailable' using errcode = 'PT404';
    end if;
    perform finance_private.require_workspace_version(expected_version, workspace.data_version);
    opening_amount := finance_private.setup_baisa(payload -> 'amount_baisa');
    if opening_amount is null then
      raise exception 'An opening liability is required' using errcode = '22023';
    end if;
    update finance_private.obligations set opening_outstanding_baisa = opening_amount
    where user_id = owner_id and id = arrangement_key;
    perform finance_private.validate_entrusted_history(arrangement_key, workspace.opening_date);
    opening_totals := public.get_workspace_setup(true) -> 'totals';
    if (opening_totals ->> 'allocated')::numeric > greatest(
      (opening_totals ->> 'cash')::numeric - (opening_totals ->> 'entrusted')::numeric
        - (opening_totals ->> 'payables')::numeric, 0
    ) then
      raise exception 'Opening allocations exceed available funds' using errcode = 'P5004';
    end if;
    perform finance_private.validate_savings_capacity(workspace.opening_date, arrangement.opening_outstanding_baisa,
      workspace.opening_date, opening_amount);
    update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
    return arrangement_key;
  end if;

  select t.* into previous from finance_private.financial_transactions t
  where t.user_id = owner_id and t.id = transaction_key;

  if operation <> 'void' then
    proposed.kind := payload ->> 'kind';
    proposed.amount_baisa := finance_private.setup_baisa(payload -> 'amount_baisa');
    proposed.effective_on := finance_private.setup_date(payload -> 'effective_on');
    proposed.description := finance_private.setup_text(payload -> 'description');
    proposed.notes := finance_private.setup_text(payload -> 'notes');
    proposed.source_account_id := (payload ->> 'source_account_id')::uuid;
    proposed.destination_account_id := (payload ->> 'destination_account_id')::uuid;
    if proposed.amount_baisa is null or proposed.amount_baisa <= 0 or proposed.description is null
      or proposed.kind is null or proposed.kind not in (
        'entrusted_initial', 'entrusted_top_up', 'entrusted_use', 'entrusted_return', 'transfer'
      ) or payload ?| array['category_id', 'goal_id', 'obligation_id', 'user_id']
      or (proposed.kind in ('entrusted_initial', 'entrusted_top_up')
        and (proposed.source_account_id is not null or proposed.destination_account_id is null))
      or (proposed.kind in ('entrusted_use', 'entrusted_return')
        and (proposed.source_account_id is null or proposed.destination_account_id is not null))
      or (proposed.kind = 'transfer' and (proposed.source_account_id is null
        or proposed.destination_account_id is null or proposed.source_account_id = proposed.destination_account_id)) then
      raise exception 'Invalid entrusted movement' using errcode = '22023';
    end if;
    if proposed.kind = 'entrusted_use' and (payload -> 'authorized') is distinct from 'true'::jsonb then
      raise exception 'Confirm that this payment settles an amount owed to the owner' using errcode = 'P6003';
    end if;
    if proposed.effective_on is null or proposed.effective_on < workspace.opening_date then
      raise exception 'Invalid movement date' using errcode = 'P5003';
    end if;
  end if;

  if operation = 'create' and proposed.kind = 'entrusted_initial' then
    owner_name := finance_private.setup_text(payload -> 'counterparty');
    if owner_name is null then
      raise exception 'Counterparty is required' using errcode = '22023';
    end if;
  end if;

  if operation = 'create' and previous.id is not null then
    if arrangement.id is not null and previous.voided_at is null
      and previous.obligation_id = arrangement.id
      and (proposed.kind <> 'entrusted_initial' or arrangement.counterparty = owner_name)
      and (previous.kind, previous.amount_baisa, previous.effective_on, previous.description, previous.notes,
        previous.source_account_id, previous.destination_account_id)
      is not distinct from (proposed.kind, proposed.amount_baisa, proposed.effective_on, proposed.description,
        proposed.notes, proposed.source_account_id, proposed.destination_account_id) then
      return arrangement_key;
    end if;
    raise exception 'Transaction identifier already used' using errcode = 'PT409';
  end if;
  if operation = 'create' and proposed.kind = 'entrusted_initial' and arrangement.id is not null then
    raise exception 'Arrangement identifier already used' using errcode = 'PT409';
  end if;
  if (operation <> 'create' or proposed.kind <> 'entrusted_initial') and arrangement.id is null then
    raise exception 'Entrusted arrangement unavailable' using errcode = 'PT404';
  end if;
  if operation <> 'create' and (previous.id is null or previous.voided_at is not null
    or previous.obligation_id is distinct from arrangement_key) then
    raise exception 'Entrusted movement unavailable' using errcode = 'PT404';
  end if;
  if operation = 'edit' and (proposed.kind = 'entrusted_initial') <> (previous.kind = 'entrusted_initial') then
    raise exception 'An edit cannot change whether the movement is the initial receipt' using errcode = '22023';
  end if;
  perform finance_private.require_workspace_version(expected_version, workspace.data_version);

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
      raise exception 'Invalid movement date' using errcode = 'P5003';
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
      if proposed.kind = 'entrusted_initial' then
        insert into finance_private.obligations (id, user_id, kind, counterparty, account_id)
        values (arrangement_key, owner_id, 'entrusted', owner_name, proposed.destination_account_id);
      end if;
      insert into finance_private.financial_transactions (id, user_id, kind, amount_baisa, effective_on,
        description, notes, source_account_id, destination_account_id, obligation_id)
      values (transaction_key, owner_id, proposed.kind, proposed.amount_baisa, proposed.effective_on,
        proposed.description, proposed.notes, proposed.source_account_id, proposed.destination_account_id, arrangement_key);
    when 'edit' then
      update finance_private.financial_transactions
      set kind = proposed.kind, amount_baisa = proposed.amount_baisa, effective_on = proposed.effective_on,
        description = proposed.description, notes = proposed.notes, source_account_id = proposed.source_account_id,
        destination_account_id = proposed.destination_account_id
      where user_id = owner_id and id = transaction_key;
      if proposed.kind = 'entrusted_initial' and proposed.destination_account_id <> previous.destination_account_id then
        update finance_private.obligations set account_id = proposed.destination_account_id
        where user_id = owner_id and id = arrangement_key;
      end if;
    when 'void' then
      update finance_private.financial_transactions set voided_at = statement_timestamp()
      where user_id = owner_id and id = transaction_key;
  end case;

  perform finance_private.validate_entrusted_history(arrangement_key,
    least(previous.effective_on, proposed.effective_on));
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
  return arrangement_key;
end;
$$;

create or replace function public.save_principal_movement(
  operation text, direction text, arrangement_key uuid, transaction_key uuid, payload jsonb, expected_version text
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  workspace finance_private.profiles := finance_private.lock_core_workspace();
  owner_id uuid := workspace.user_id;
  arrangement finance_private.obligations;
  previous finance_private.financial_transactions;
  proposed finance_private.financial_transactions;
  origination_kind text;
  repayment_kind text;
  is_origination boolean;
  new_origination boolean;
  person text;
  due_date date;
  opening_amount bigint;
  original_amount bigint;
  original_date date;
  opening_totals jsonb;
  affected record;
begin
  if direction is null or direction not in ('receivable', 'payable')
    or arrangement_key is null or operation is null or operation not in ('create', 'edit', 'void', 'opening')
    or (operation = 'opening') <> (transaction_key is null)
    or jsonb_typeof(payload) is distinct from 'object'
    or payload ?| array['category_id', 'goal_id', 'obligation_id', 'user_id'] then
    raise exception 'Invalid principal operation' using errcode = '22023';
  end if;

  origination_kind := case direction when 'receivable' then 'principal_lent' else 'principal_borrowed' end;
  repayment_kind := case direction when 'receivable' then 'principal_collected' else 'principal_repaid' end;
  select o.* into arrangement from finance_private.obligations o
  where o.user_id = owner_id and o.id = arrangement_key and o.kind = direction;

  if operation = 'opening' then
    if arrangement.opening_outstanding_baisa is null then
      raise exception 'Opening obligation unavailable' using errcode = 'PT404';
    end if;
    perform finance_private.require_workspace_version(expected_version, workspace.data_version);
    opening_amount := finance_private.setup_baisa(payload -> 'amount_baisa');
    original_amount := case when payload ? 'original_amount_baisa'
      then finance_private.setup_baisa(nullif(payload -> 'original_amount_baisa', 'null'::jsonb))
      else arrangement.original_amount_baisa end;
    original_date := case when payload ? 'original_on'
      then finance_private.setup_date(nullif(payload -> 'original_on', 'null'::jsonb))
      else arrangement.original_on end;
    if original_date > workspace.opening_date then
      raise exception 'Original date must be on or before workspace opening' using errcode = 'P7004';
    end if;
    if opening_amount is null or original_amount <= 0 or opening_amount > original_amount then
      raise exception 'Opening principal must fit the recorded original amount' using errcode = 'P7003';
    end if;
    update finance_private.obligations set opening_outstanding_baisa = opening_amount,
      original_amount_baisa = original_amount, original_on = original_date
    where user_id = owner_id and id = arrangement_key;
    perform finance_private.validate_principal_history(arrangement_key, workspace.opening_date);
    if direction = 'payable' then
      opening_totals := public.get_workspace_setup(true) -> 'totals';
      if (opening_totals ->> 'allocated')::numeric > greatest(
        (opening_totals ->> 'cash')::numeric - (opening_totals ->> 'entrusted')::numeric
          - (opening_totals ->> 'payables')::numeric, 0
      ) then
        raise exception 'Opening allocations exceed available funds' using errcode = 'P5004';
      end if;
      perform finance_private.validate_savings_capacity(workspace.opening_date, arrangement.opening_outstanding_baisa,
        workspace.opening_date, opening_amount);
    end if;
    update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
    return arrangement_key;
  end if;

  select t.* into previous from finance_private.financial_transactions t
  where t.user_id = owner_id and t.id = transaction_key;
  if operation <> 'void' then
    proposed.kind := payload ->> 'kind';
    proposed.amount_baisa := finance_private.setup_baisa(payload -> 'amount_baisa');
    proposed.effective_on := finance_private.setup_date(payload -> 'effective_on');
    proposed.description := finance_private.setup_text(payload -> 'description');
    proposed.notes := finance_private.setup_text(nullif(payload -> 'notes', 'null'::jsonb));
    if proposed.kind is null or proposed.kind not in (origination_kind, repayment_kind)
      or proposed.amount_baisa is null or proposed.amount_baisa <= 0 or proposed.description is null
      or nullif(payload ->> 'account_id', '') is null then
      raise exception 'Invalid principal movement' using errcode = '22023';
    end if;
    if proposed.kind in ('principal_lent', 'principal_repaid') then
      proposed.source_account_id := (payload ->> 'account_id')::uuid;
    else
      proposed.destination_account_id := (payload ->> 'account_id')::uuid;
    end if;
    if proposed.effective_on is null or proposed.effective_on < workspace.opening_date then
      raise exception 'Invalid movement date' using errcode = 'P5003';
    end if;
    if proposed.kind = origination_kind then
      person := finance_private.setup_text(payload -> 'counterparty');
      due_date := finance_private.setup_date(nullif(payload -> 'due_on', 'null'::jsonb));
      if person is null or (payload ->> 'due_on' is not null and due_date is null) then
        raise exception 'Invalid principal arrangement details' using errcode = '22023';
      end if;
    end if;
  end if;
  is_origination := coalesce(proposed.kind = origination_kind, false);
  new_origination := operation = 'create' and is_origination;

  if operation = 'create' and previous.id is not null then
    if arrangement.id is not null and previous.voided_at is null
      and previous.obligation_id = arrangement.id
      and (not is_origination or (arrangement.counterparty, arrangement.due_on) is not distinct from (person, due_date))
      and (previous.kind, previous.amount_baisa, previous.effective_on, previous.description, previous.notes,
        previous.source_account_id, previous.destination_account_id)
      is not distinct from (proposed.kind, proposed.amount_baisa, proposed.effective_on, proposed.description,
        proposed.notes, proposed.source_account_id, proposed.destination_account_id) then
      return arrangement_key;
    end if;
    raise exception 'Transaction identifier already used' using errcode = 'PT409';
  end if;
  if new_origination and arrangement.id is not null then
    raise exception 'Obligation identifier already used' using errcode = 'PT409';
  end if;
  if not new_origination and arrangement.id is null then
    raise exception 'Principal obligation unavailable' using errcode = 'PT404';
  end if;
  if operation <> 'create' and (previous.id is null or previous.voided_at is not null
    or previous.obligation_id is distinct from arrangement_key or previous.kind not in (origination_kind, repayment_kind)) then
    raise exception 'Principal movement unavailable' using errcode = 'PT404';
  end if;
  if operation = 'edit' and previous.kind <> proposed.kind then
    raise exception 'A correction cannot change the principal movement type' using errcode = '22023';
  end if;
  perform finance_private.require_workspace_version(expected_version, workspace.data_version);

  if operation <> 'void' then
    select a.id, a.opening_date, a.deactivated_on into affected from finance_private.financial_accounts a
    where a.user_id = owner_id and a.id = coalesce(proposed.source_account_id, proposed.destination_account_id);
    if affected.id is null then
      raise exception 'Account unavailable' using errcode = 'PT404';
    end if;
    if proposed.effective_on < affected.opening_date then
      raise exception 'Invalid movement date' using errcode = 'P5003';
    end if;
    if affected.deactivated_on is not null and (
      proposed.effective_on > affected.deactivated_on
      or not coalesce(affected.id in (previous.source_account_id, previous.destination_account_id), false)
    ) then
      raise exception 'Account is inactive' using errcode = 'P5006';
    end if;
  end if;

  if operation in ('edit', 'void') then
    insert into finance_private.transaction_revisions (user_id, transaction_id, action, previous_values)
    values (owner_id, previous.id, operation, (to_jsonb(previous) - 'user_id')
      || jsonb_build_object('amount_baisa', previous.amount_baisa::text)
      || case when previous.kind = origination_kind
        then jsonb_build_object('counterparty', arrangement.counterparty, 'due_on', arrangement.due_on)
        else '{}'::jsonb end);
  end if;

  case operation
    when 'create' then
      if new_origination then
        insert into finance_private.obligations (id, user_id, kind, counterparty, due_on)
        values (arrangement_key, owner_id, direction, person, due_date);
      end if;
      insert into finance_private.financial_transactions (id, user_id, kind, amount_baisa, effective_on,
        description, notes, source_account_id, destination_account_id, obligation_id)
      values (transaction_key, owner_id, proposed.kind, proposed.amount_baisa, proposed.effective_on,
        proposed.description, proposed.notes, proposed.source_account_id, proposed.destination_account_id, arrangement_key);
    when 'edit' then
      update finance_private.financial_transactions
      set amount_baisa = proposed.amount_baisa, effective_on = proposed.effective_on,
        description = proposed.description, notes = proposed.notes, source_account_id = proposed.source_account_id,
        destination_account_id = proposed.destination_account_id
      where user_id = owner_id and id = transaction_key;
      if is_origination then
        update finance_private.obligations set counterparty = person, due_on = due_date
        where user_id = owner_id and id = arrangement_key;
      end if;
    when 'void' then
      update finance_private.financial_transactions set voided_at = statement_timestamp()
      where user_id = owner_id and id = transaction_key;
  end case;

  perform finance_private.validate_principal_history(arrangement_key, least(previous.effective_on, proposed.effective_on));
  for affected in
    select changes.account_id, min(changes.effective_on) as first_on
    from (values
      (coalesce(previous.source_account_id, previous.destination_account_id), previous.effective_on),
      (coalesce(proposed.source_account_id, proposed.destination_account_id), proposed.effective_on)
    ) changes(account_id, effective_on)
    where changes.account_id is not null group by changes.account_id
  loop
    perform finance_private.validate_account_history(affected.account_id, affected.first_on);
  end loop;
  if direction = 'receivable' and operation in ('edit', 'void') then
    perform finance_private.validate_savings_capacity(previous.effective_on,
      case previous.kind when 'principal_collected' then -previous.amount_baisa::numeric else previous.amount_baisa::numeric end,
      proposed.effective_on, case proposed.kind when 'principal_collected' then -proposed.amount_baisa::numeric
        else coalesce(proposed.amount_baisa::numeric, 0) end);
  end if;
  update finance_private.profiles set data_version = data_version + 1 where user_id = owner_id;
  return arrangement_key;
end;
$$;
