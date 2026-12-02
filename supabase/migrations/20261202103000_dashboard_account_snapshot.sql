create or replace function public.get_dashboard()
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
  account_data jsonb;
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

  -- Reuse the Accounts read and feed its full balance set into the existing position calculation.
  account_data := public.get_core_workspace('accounts') -> 'accounts';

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
      'position', finance_private.current_financial_position(today, account_data),
      'active_accounts', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.item -> 'id', 'name', a.item -> 'name', 'current_baisa', a.item -> 'current_baisa'
      ) order by a.ordinal), '[]'::jsonb)
      from jsonb_array_elements(account_data) with ordinality as a(item, ordinal)
      where a.item -> 'deactivated_on' = 'null'::jsonb),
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
