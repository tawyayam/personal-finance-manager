create function finance_private.ordinary_activity(from_on date, through_on date)
returns table (id uuid, kind text, category_id uuid, amount_baisa bigint, description text, effective_on date)
language sql
stable
security invoker
set search_path = ''
as $$
  select t.id, t.kind, t.category_id, t.amount_baisa, t.description, t.effective_on
  from finance_private.financial_transactions t
  where t.user_id = (select auth.uid()) and t.kind in ('income', 'expense') and t.voided_at is null
    and t.effective_on between from_on and through_on;
$$;

revoke all on function finance_private.ordinary_activity(date, date) from public, anon, authenticated, service_role;
grant execute on function finance_private.ordinary_activity(date, date) to authenticated;

-- Share the existing monthly limit and spending rules with the reporting reads.
create function finance_private.budget_summary(month_on date, through_on date, selected_category uuid default null)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with spending as (
    select t.category_id, sum(t.amount_baisa) as spent
    from finance_private.ordinary_activity(month_on, through_on) t
    where t.kind = 'expense'
    group by t.category_id
  ), overall as (
    select (select b.overall_limit_baisa from finance_private.budgets b
      where b.user_id = (select auth.uid()) and b.month_start = month_on) as cap,
      coalesce((select sum(s.spent) from spending s), 0) as spent
  ), categories as (
    select c.id, c.name, c.is_archived, l.limit_baisa as cap, coalesce(s.spent, 0) as spent
    from finance_private.categories c
    left join spending s on s.category_id = c.id
    left join finance_private.budget_category_limits l on l.user_id = c.user_id and l.category_id = c.id
      and l.month_start = month_on
    where c.user_id = (select auth.uid()) and c.kind = 'expense'
      and (not c.is_archived or l.limit_baisa is not null or s.spent is not null or c.id = selected_category)
  )
  select jsonb_build_object(
    'month_start', month_on,
    'overall', jsonb_build_object('limit_baisa', o.cap::text, 'spent_baisa', o.spent::text,
      'remaining_baisa', (o.cap - o.spent)::text),
    'categories', coalesce((select jsonb_agg(jsonb_build_object(
      'id', c.id, 'name', c.name, 'is_archived', c.is_archived,
      'limit_baisa', c.cap::text, 'spent_baisa', c.spent::text, 'remaining_baisa', (c.cap - c.spent)::text
    ) order by c.is_archived, c.name, c.id) from categories c), '[]'::jsonb)
  ) from overall o;
$$;

revoke all on function finance_private.budget_summary(date, date, uuid) from public, anon, authenticated, service_role;
grant execute on function finance_private.budget_summary(date, date, uuid) to authenticated;

create or replace function public.get_budget_workspace(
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
  through_on date;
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

  through_on := least(today, (selected_month + interval '1 month - 1 day')::date);
  return finance_private.budget_summary(selected_month, through_on, category_key) || (
    with history as (
      select e.id, e.amount_baisa, e.description, e.effective_on, c.name as category_name
      from finance_private.ordinary_activity(selected_month, through_on) e
      join finance_private.categories c on c.user_id = owner_id and c.id = e.category_id
      where e.kind = 'expense' and (category_key is null or e.category_id = category_key)
      order by e.effective_on desc, e.id desc limit 51 offset page_offset
    ), history_page as (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', h.id, 'amount_baisa', h.amount_baisa::text, 'description', h.description,
        'effective_on', h.effective_on, 'category_name', h.category_name
      ) order by h.effective_on desc, h.id desc), '[]'::jsonb) as items, count(*) > 50 as has_more from history h
    )
    select jsonb_build_object(
      'today', today, 'data_version', workspace.data_version::text,
      'expenses', case when h.has_more then h.items - 50 else h.items end, 'has_more', h.has_more
    ) from history_page h
  );
end;
$$;

create function public.get_dashboard()
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  month_start date := date_trunc('month', today::timestamp)::date;
  workspace_start date;
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select p.opening_date into workspace_start from finance_private.profiles p where p.user_id = owner_id;
  if workspace_start is null then
    raise exception 'Complete workspace setup' using errcode = 'P5002';
  end if;

  if workspace_start > today then
    return jsonb_build_object('status', 'unavailable', 'today', today, 'opening_date', workspace_start);
  end if;

  return (
    with recent as (
      select t.id, t.kind, t.amount_baisa, t.effective_on, t.description, t.user_id,
        t.source_account_id, t.destination_account_id, t.category_id, t.obligation_id, t.goal_id
      from finance_private.financial_transactions t
      where t.user_id = owner_id and t.voided_at is null and t.effective_on <= today
      order by t.effective_on desc, t.id desc limit 5
    )
    select jsonb_build_object(
      'status', 'ready', 'today', today, 'month_start', month_start,
      'position', finance_private.current_financial_position(today, null),
      'budget', finance_private.budget_summary(month_start, today),
      'income_baisa', (select coalesce(sum(t.amount_baisa), 0)::text
        from finance_private.ordinary_activity(month_start, today) t where t.kind = 'income'),
      'recent', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', t.id, 'kind', t.kind, 'amount_baisa', t.amount_baisa::text,
        'effective_on', t.effective_on, 'description', t.description, 'notes', null, 'is_voided', false,
        'source_account_id', t.source_account_id, 'destination_account_id', t.destination_account_id,
        'source_name', a.name, 'destination_name', d.name, 'category_id', t.category_id, 'category_name', c.name,
        'obligation_id', t.obligation_id, 'obligation_owner', o.counterparty, 'goal_id', t.goal_id, 'goal_name', g.name
      ) order by t.effective_on desc, t.id desc), '[]'::jsonb)
      from recent t
      left join finance_private.financial_accounts a on a.user_id = t.user_id and a.id = t.source_account_id
      left join finance_private.financial_accounts d on d.user_id = t.user_id and d.id = t.destination_account_id
      left join finance_private.categories c on c.user_id = t.user_id and c.id = t.category_id
      left join finance_private.obligations o on o.user_id = t.user_id and o.id = t.obligation_id
      left join finance_private.savings_goals g on g.user_id = t.user_id and g.id = t.goal_id)
    )
  );
end;
$$;

create function public.get_financial_report(
  view_name text, from_on date default null, through_on date default null,
  account_key uuid default null, category_key uuid default null, month_key date default null,
  page_offset integer default 0
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  month_start date := date_trunc('month', today::timestamp)::date;
  workspace_start date;
  report_start date;
  report_end date;
  budget_month date := coalesce(month_key, month_start);
  selected_account uuid := account_key;
  account_start date;
  context jsonb;
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select p.opening_date into workspace_start from finance_private.profiles p where p.user_id = owner_id;
  if workspace_start is null then
    raise exception 'Complete workspace setup' using errcode = 'P5002';
  end if;

  if view_name is null or view_name not in ('position', 'activity', 'accounts', 'budget')
    or (from_on is not null and from_on not between date '0001-01-01' and date '9999-12-31')
    or (through_on is not null and through_on not between date '0001-01-01' and date '9999-12-31')
    or (month_key is not null and (month_key not between date '0001-01-01' and date '9999-12-31'
      or extract(day from month_key) <> 1))
    or (from_on is not null and through_on is not null and from_on > through_on)
    or (view_name not in ('activity', 'accounts') and from_on is not null)
    or (view_name = 'budget' and through_on is not null)
    or (view_name <> 'budget' and month_key is not null)
    or (view_name <> 'accounts' and account_key is not null)
    or (view_name <> 'activity' and category_key is not null)
    or page_offset is null or page_offset < 0 or (view_name not in ('accounts', 'activity') and page_offset <> 0) then
    raise exception 'Invalid report filters' using errcode = '22023';
  end if;

  if account_key is not null and not exists (
    select 1 from finance_private.financial_accounts a where a.user_id = owner_id and a.id = account_key
  ) or category_key is not null and not exists (
    select 1 from finance_private.categories c where c.user_id = owner_id and c.id = category_key
  ) then
    raise exception 'Report selection unavailable' using errcode = 'PT404';
  end if;

  context := jsonb_build_object('view', view_name, 'today', today, 'opening_date', workspace_start);
  if view_name = 'budget' then
    if workspace_start > today or budget_month > month_start
      or budget_month < date_trunc('month', workspace_start::timestamp)::date then
      return context || jsonb_build_object('status', 'unavailable');
    end if;
    return context || jsonb_build_object('status', 'ready', 'budget',
      finance_private.budget_summary(budget_month, least(today, (budget_month + interval '1 month - 1 day')::date)));
  end if;

  report_end := coalesce(through_on, today);
  if view_name = 'position' then
    if report_end < workspace_start or report_end > today then
      return context || jsonb_build_object('status', 'unavailable');
    end if;
    return context || (
      with outstanding as (
        select o.id, o.kind, o.counterparty, coalesce(b.closing_baisa, 0) as balance
        from finance_private.obligations o
        left join lateral (
          select c.effective_on, c.closing_baisa from finance_private.entrusted_closing_balances(o.id) c
          where o.kind = 'entrusted' and c.effective_on <= report_end
          union all
          select c.effective_on, c.closing_baisa from finance_private.principal_closing_balances(o.id) c
          where o.kind in ('receivable', 'payable') and c.effective_on <= report_end
          order by effective_on desc limit 1
        ) b on true
        where o.user_id = owner_id
      ), reserves as (
        select g.id, g.name, finance_private.savings_reserved(g.id, report_end) as reserved
        from finance_private.savings_goals g where g.user_id = owner_id
      ), accounts as (
        select a.id, a.name, b.closing_baisa
        from finance_private.financial_accounts a
        cross join lateral (
          select c.closing_baisa from finance_private.account_closing_balances(a.id) c
          where c.effective_on <= report_end order by c.effective_on desc limit 1
        ) b
        where a.user_id = owner_id
      ), account_list as (
        select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'current_baisa', a.closing_baisa::text)
          order by a.name, a.id), '[]'::jsonb) as items
        from accounts a
      )
      select jsonb_build_object(
        'status', 'ready', 'as_of', report_end,
        'position', finance_private.current_financial_position(report_end, a.items),
        'accounts', a.items,
        'obligations', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', o.id, 'kind', o.kind, 'name', o.counterparty, 'amount_baisa', o.balance::text
        ) order by o.kind, o.counterparty, o.id), '[]'::jsonb) from outstanding o where o.balance > 0),
        'savings', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', g.id, 'name', g.name, 'amount_baisa', g.reserved::text
        ) order by g.name, g.id), '[]'::jsonb) from reserves g where g.reserved > 0)
      ) from account_list a
    );
  end if;

  report_end := least(report_end, today);
  if report_end < workspace_start or (from_on is not null and from_on > report_end) then
    return context || jsonb_build_object('status', 'unavailable');
  end if;
  report_start := greatest(workspace_start, coalesce(from_on,
    case when view_name = 'activity' then (date_trunc('month', report_end::timestamp) - interval '5 months')::date
      else date_trunc('month', report_end::timestamp)::date end));
  context := context || jsonb_build_object('status', 'ready', 'from_on', report_start, 'through_on', report_end);

  if view_name = 'activity' then
    return context || (
      with activity as (
        select t.kind, t.category_id, t.amount_baisa, t.effective_on
        from finance_private.ordinary_activity(report_start, report_end) t
        where category_key is null or t.category_id = category_key
      ), totals as (
        select coalesce(sum(t.amount_baisa) filter (where t.kind = 'income'), 0) as income,
          coalesce(sum(t.amount_baisa) filter (where t.kind = 'expense'), 0) as expense
        from activity t
      ), breakdown as (
        select c.id, c.name, c.kind, sum(t.amount_baisa) as total
        from activity t join finance_private.categories c on c.user_id = owner_id and c.id = t.category_id
        group by c.id, c.name, c.kind
      ), months as (
        select date_trunc('month', t.effective_on::timestamp)::date as month,
          coalesce(sum(t.amount_baisa) filter (where t.kind = 'income'), 0) as income,
          coalesce(sum(t.amount_baisa) filter (where t.kind = 'expense'), 0) as expense
        from activity t group by 1
      ), month_page as (
        select s.month::date as month
        from generate_series(date_trunc('month', report_start::timestamp),
          date_trunc('month', report_end::timestamp), interval '1 month') s(month)
        order by s.month limit 51 offset page_offset
      ), monthly_values as (
        select coalesce(jsonb_agg(jsonb_build_object(
          'month_start', s.month,
          'partial', s.month < report_start or (s.month + interval '1 month - 1 day')::date > report_end,
          'income_baisa', coalesce(m.income, 0)::text, 'expense_baisa', coalesce(m.expense, 0)::text
        ) order by s.month), '[]'::jsonb) as items, count(*) > 50 as has_more,
        greatest(coalesce((select max(greatest(n.income, n.expense)) from months n), 0), 0)::text as scale
        from month_page s left join months m on m.month = s.month
      )
      select jsonb_build_object(
        'income_baisa', totals.income::text, 'expense_baisa', totals.expense::text,
        'category_options', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', c.id, 'name', c.name, 'kind', c.kind, 'is_archived', c.is_archived
        ) order by c.kind, c.is_archived, c.name, c.id), '[]'::jsonb)
        from finance_private.categories c where c.user_id = owner_id),
        'breakdown', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', b.id, 'name', b.name, 'kind', b.kind, 'amount_baisa', b.total::text
        ) order by b.kind, b.total desc, b.name, b.id), '[]'::jsonb) from breakdown b),
        'months', case when m.has_more then m.items - 50 else m.items end,
        'has_more', m.has_more, 'monthly_scale_baisa', m.scale
      ) from totals cross join monthly_values m
    );
  end if;

  if selected_account is null then
    select a.id, a.opening_date into selected_account, account_start
    from finance_private.financial_accounts a where a.user_id = owner_id
    order by (a.opening_date > report_end), a.deactivated_on nulls first, a.name, a.id limit 1;
  else
    select a.opening_date into account_start from finance_private.financial_accounts a
    where a.user_id = owner_id and a.id = selected_account;
  end if;

  return context || (
    with balances as (
      select b.effective_on, b.closing_baisa from finance_private.account_closing_balances(selected_account) b
      where b.effective_on <= report_end
    ), points as (
      select b.effective_on, b.closing_baisa from balances b
      where b.effective_on between report_start and report_end
      union all
      select report_start, b.closing_baisa from (
        select c.closing_baisa from balances c
        where c.effective_on <= report_start order by c.effective_on desc limit 1
      ) b where not exists (select 1 from balances c where c.effective_on = report_start)
      union all
      select report_end, b.closing_baisa from (
        select c.closing_baisa from balances c order by c.effective_on desc limit 1
      ) b where report_start <> report_end and not exists (select 1 from balances c where c.effective_on = report_end)
    ), page as (
      select p.* from points p order by p.effective_on desc limit 51 offset page_offset
    )
    select jsonb_build_object(
      'account_id', selected_account, 'account_opening_date', account_start,
      'account_options', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'name', a.name, 'deactivated_on', a.deactivated_on
      ) order by a.deactivated_on nulls first, a.name, a.id), '[]'::jsonb)
      from finance_private.financial_accounts a where a.user_id = owner_id),
      'balances', case when p.has_more then p.items - 50 else p.items end, 'has_more', p.has_more
    ) from (
      select coalesce(jsonb_agg(jsonb_build_object(
        'effective_on', p.effective_on, 'amount_baisa', p.closing_baisa::text
      ) order by p.effective_on desc), '[]'::jsonb) as items, count(*) > 50 as has_more from page p
    ) p
  );
end;
$$;

revoke all on function public.get_dashboard(),
  public.get_financial_report(text, date, date, uuid, uuid, date, integer) from public, anon, authenticated, service_role;
grant execute on function public.get_dashboard(),
  public.get_financial_report(text, date, date, uuid, uuid, date, integer) to authenticated;
