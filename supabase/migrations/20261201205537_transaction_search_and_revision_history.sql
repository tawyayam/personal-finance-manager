grant select (id, user_id, transaction_id, action, changed_at, previous_values)
  on finance_private.transaction_revisions to authenticated;

create policy revisions_read_own on finance_private.transaction_revisions for select to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()));

create function public.search_transactions(
  from_on date default null,
  through_on date default null,
  amount_baisa text default null,
  account_key uuid default null,
  kind_key text default null,
  category_key uuid default null,
  description_query text default null,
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
  first_on date := coalesce(from_on, through_on);
  last_on date := coalesce(through_on, from_on);
  exact_baisa bigint;
  search_term text := nullif(btrim(description_query), '');
  transaction_data jsonb;
  more_transactions boolean;
begin
  if owner_id is null or not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from finance_private.profiles p where p.user_id = owner_id and p.opening_date is not null
  ) then
    raise exception 'Complete workspace setup' using errcode = 'P5002';
  end if;
  if page_offset is null or page_offset < 0 or char_length(search_term) > 200
    or first_on > last_on or not isfinite(first_on) or not isfinite(last_on)
    or first_on < date '0001-01-01' or last_on > date '9999-12-31'
    or kind_key not in ('income', 'expense', 'transfer', 'entrusted_initial', 'entrusted_top_up',
      'entrusted_use', 'entrusted_return', 'principal_lent', 'principal_collected', 'principal_borrowed',
      'principal_repaid', 'savings_allocate', 'savings_release') then
    raise exception 'Invalid transaction search' using errcode = '22023';
  end if;

  exact_baisa := finance_private.setup_baisa(to_jsonb(amount_baisa));
  if (account_key is not null and not exists (
    select 1 from finance_private.financial_accounts a where a.user_id = owner_id and a.id = account_key
  )) or (category_key is not null and not exists (
    select 1 from finance_private.categories c where c.user_id = owner_id and c.id = category_key
  )) then
    raise exception 'Filter unavailable' using errcode = 'PT404';
  end if;

  with items as (
    select t.* from finance_private.financial_transactions t
    where t.user_id = owner_id
      and (first_on is null or t.effective_on between first_on and last_on)
      and (exact_baisa is null or t.amount_baisa = exact_baisa)
      and (account_key is null or account_key in (t.source_account_id, t.destination_account_id))
      and (kind_key is null or t.kind = kind_key)
      and (category_key is null or t.category_id = category_key)
      and (search_term is null or strpos(lower(t.description), lower(search_term)) > 0)
    order by t.effective_on desc, t.id desc
    limit 51 offset page_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', t.id, 'kind', t.kind, 'amount_baisa', t.amount_baisa::text,
    'effective_on', t.effective_on, 'description', t.description, 'notes', t.notes,
    'source_account_id', t.source_account_id, 'destination_account_id', t.destination_account_id,
    'source_name', s.name, 'destination_name', d.name, 'category_id', t.category_id, 'category_name', c.name,
    'obligation_id', t.obligation_id, 'obligation_owner', o.counterparty,
    'goal_id', t.goal_id, 'goal_name', g.name, 'is_voided', t.voided_at is not null,
    'is_corrected', exists (
      select 1 from finance_private.transaction_revisions r
      where r.user_id = owner_id and r.transaction_id = t.id and r.action = 'edit'
    )
  ) order by t.effective_on desc, t.id desc), '[]'::jsonb), count(*) > 50
  into transaction_data, more_transactions
  from items t
  left join finance_private.financial_accounts s on s.user_id = t.user_id and s.id = t.source_account_id
  left join finance_private.financial_accounts d on d.user_id = t.user_id and d.id = t.destination_account_id
  left join finance_private.categories c on c.user_id = t.user_id and c.id = t.category_id
  left join finance_private.obligations o on o.user_id = t.user_id and o.id = t.obligation_id
  left join finance_private.savings_goals g on g.user_id = t.user_id and g.id = t.goal_id;

  return jsonb_build_object(
    'today', (statement_timestamp() at time zone 'Asia/Muscat')::date,
    'has_transactions', more_transactions or transaction_data <> '[]'::jsonb or exists (
      select 1 from finance_private.financial_transactions t where t.user_id = owner_id
    ),
    'transactions', case when more_transactions then transaction_data - 50 else transaction_data end,
    'has_more', more_transactions,
    'accounts', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'name', a.name, 'deactivated_on', a.deactivated_on
      ) order by a.deactivated_on nulls first, a.name, a.id), '[]'::jsonb)
      from finance_private.financial_accounts a where a.user_id = owner_id),
    'categories', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'kind', c.kind, 'is_archived', c.is_archived
      ) order by c.is_archived, c.name, c.id), '[]'::jsonb)
      from finance_private.categories c where c.user_id = owner_id)
  );
end;
$$;

create function public.get_transaction_history(transaction_key uuid, page_offset integer default 0)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  workspace jsonb;
  revision_data jsonb;
  more_revisions boolean;
begin
  if owner_id is null or not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  if transaction_key is null or page_offset is null or page_offset < 0 then
    raise exception 'Invalid transaction history read' using errcode = '22023';
  end if;
  workspace := public.get_core_workspace('transaction', transaction_key);
  if workspace -> 'transactions' = '[]'::jsonb then
    raise exception 'Transaction unavailable' using errcode = 'PT404';
  end if;

  with items as (
    select r.id, r.action, r.changed_at, r.previous_values
    from finance_private.transaction_revisions r
    where r.user_id = owner_id and r.transaction_id = transaction_key
    order by r.changed_at desc, r.id desc
    limit 51 offset page_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', r.id, 'action', r.action, 'changed_at', r.changed_at,
    'previous_values', r.previous_values,
    'current_labels', jsonb_build_object(
      'source_account', s.name, 'destination_account', d.name, 'category', c.name,
      'obligation', o.counterparty, 'goal', g.name
    )
  ) order by r.changed_at desc, r.id desc), '[]'::jsonb), count(*) > 50
  into revision_data, more_revisions
  from items r
  left join finance_private.financial_accounts s
    on s.user_id = owner_id and s.id = (r.previous_values ->> 'source_account_id')::uuid
  left join finance_private.financial_accounts d
    on d.user_id = owner_id and d.id = (r.previous_values ->> 'destination_account_id')::uuid
  left join finance_private.categories c
    on c.user_id = owner_id and c.id = (r.previous_values ->> 'category_id')::uuid
  left join finance_private.obligations o
    on o.user_id = owner_id and o.id = (r.previous_values ->> 'obligation_id')::uuid
  left join finance_private.savings_goals g
    on g.user_id = owner_id and g.id = (r.previous_values ->> 'goal_id')::uuid;

  return jsonb_build_object(
    'transaction', workspace -> 'transactions' -> 0,
    'data_version', workspace -> 'data_version',
    'today', workspace -> 'today',
    'revisions', case when more_revisions then revision_data - 50 else revision_data end,
    'has_more', more_revisions,
    'is_corrected', exists (
      select 1 from finance_private.transaction_revisions r
      where r.user_id = owner_id and r.transaction_id = transaction_key and r.action = 'edit'
    )
  );
end;
$$;

revoke all on function public.search_transactions(date, date, text, uuid, text, uuid, text, integer),
  public.get_transaction_history(uuid, integer) from public, anon, authenticated, service_role;
grant execute on function public.search_transactions(date, date, text, uuid, text, uuid, text, integer),
  public.get_transaction_history(uuid, integer) to authenticated;
