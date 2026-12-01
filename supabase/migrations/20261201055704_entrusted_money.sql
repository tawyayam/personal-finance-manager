alter table finance_private.financial_transactions drop constraint core_transaction_shape,
  add constraint financial_transaction_shape check (
    goal_id is null and (
      (kind = 'income' and source_account_id is null and destination_account_id is not null
        and category_id is not null and obligation_id is null)
      or (kind = 'expense' and source_account_id is not null and destination_account_id is null
        and category_id is not null and obligation_id is null)
      or (kind = 'transfer' and source_account_id is not null and destination_account_id is not null
        and source_account_id <> destination_account_id and category_id is null)
      or (kind in ('entrusted_initial', 'entrusted_top_up') and source_account_id is null
        and destination_account_id is not null and category_id is null and obligation_id is not null)
      or (kind in ('entrusted_use', 'entrusted_return') and source_account_id is not null
        and destination_account_id is null and category_id is null and obligation_id is not null)
    )
  );

create index transactions_obligation_date_idx
  on finance_private.financial_transactions (user_id, obligation_id, effective_on desc, id desc)
  where obligation_id is not null;
create unique index transactions_one_entrusted_initial_idx
  on finance_private.financial_transactions (user_id, obligation_id)
  where kind = 'entrusted_initial' and voided_at is null;

-- A correction may remove an erroneous opening liability without posting a cash movement.
alter table finance_private.obligations drop constraint obligations_opening_outstanding_baisa_check,
  add constraint obligations_opening_outstanding_baisa_check check (
    opening_outstanding_baisa > 0 or (kind = 'entrusted' and opening_outstanding_baisa = 0)
  );

grant insert (id), update (account_id, opening_outstanding_baisa)
  on finance_private.obligations to authenticated;
grant insert (obligation_id) on finance_private.financial_transactions to authenticated;
grant select (is_archived) on finance_private.savings_goals to authenticated;
create policy obligations_update_own on finance_private.obligations for update to authenticated
  using (user_id = (select auth.uid()) and (select finance_private.is_google_session()))
  with check (user_id = (select auth.uid()) and (select finance_private.is_google_session()));

create function finance_private.entrusted_closing_balances(arrangement_key uuid)
returns table (effective_on date, closing_baisa numeric)
language sql
stable
security invoker
set search_path = ''
as $$
  with movements as (
    select p.opening_date as effective_on, o.opening_outstanding_baisa::numeric as delta
    from finance_private.obligations o
    join finance_private.profiles p on p.user_id = o.user_id
    where o.user_id = (select auth.uid()) and o.id = arrangement_key
      and o.kind = 'entrusted' and o.opening_outstanding_baisa is not null
    union all
    select t.effective_on,
      case
        when t.kind in ('entrusted_initial', 'entrusted_top_up') then t.amount_baisa::numeric
        when t.kind in ('entrusted_use', 'entrusted_return') then -t.amount_baisa::numeric
        else 0::numeric
      end
    from finance_private.financial_transactions t
    where t.user_id = (select auth.uid()) and t.obligation_id = arrangement_key
      and t.voided_at is null
  ), daily as (
    select movements.effective_on, sum(delta) as delta from movements group by movements.effective_on
  )
  select daily.effective_on, sum(daily.delta) over (order by daily.effective_on)
  from daily;
$$;

create function finance_private.validate_entrusted_history(arrangement_key uuid, from_on date)
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  starts_on date;
  invalid_on date;
  owner_name text;
begin
  select o.counterparty, coalesce(
    case when o.opening_outstanding_baisa is not null then p.opening_date end,
    (select t.effective_on from finance_private.financial_transactions t
      where t.user_id = o.user_id and t.obligation_id = o.id and t.kind = 'entrusted_initial'
        and t.voided_at is null)
  ) into strict owner_name, starts_on
  from finance_private.obligations o
  join finance_private.profiles p on p.user_id = o.user_id
  where o.user_id = auth.uid() and o.id = arrangement_key and o.kind = 'entrusted';

  -- Check dependencies even when a correction moves the initial receipt forward or voids it.
  select min(t.effective_on) into invalid_on
  from finance_private.financial_transactions t
  where t.user_id = auth.uid() and t.obligation_id = arrangement_key and t.voided_at is null
    and (starts_on is null or t.effective_on < starts_on);
  if invalid_on is not null then
    raise exception 'Movement requires an effective opening liability or initial receipt' using errcode = 'P6001',
      detail = jsonb_build_object('counterparty', owner_name, 'date', invalid_on)::text;
  end if;

  select min(b.effective_on) into invalid_on
  from finance_private.entrusted_closing_balances(arrangement_key) b
  where b.effective_on >= from_on and b.closing_baisa < 0;
  if invalid_on is not null then
    raise exception 'Negative closing entrusted liability' using errcode = 'P6002',
      detail = jsonb_build_object('counterparty', owner_name, 'date', invalid_on)::text;
  end if;
end;
$$;

create function public.save_entrusted_movement(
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
  if view_name is null or view_name not in ('accounts', 'account', 'categories', 'transactions', 'transaction', 'entrusted')
    or page_offset is null or page_offset < 0 then
    raise exception 'Invalid workspace read' using errcode = '22023';
  end if;

  if view_name in ('accounts', 'account', 'transaction', 'entrusted') then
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

  if view_name in ('account', 'transactions', 'transaction', 'entrusted') then
    with items as (
      select t.*, s.name as source_name, d.name as destination_name, c.name as category_name, o.counterparty as obligation_owner
      from finance_private.financial_transactions t
      left join finance_private.financial_accounts s on s.user_id = t.user_id and s.id = t.source_account_id
      left join finance_private.financial_accounts d on d.user_id = t.user_id and d.id = t.destination_account_id
      left join finance_private.categories c on c.user_id = t.user_id and c.id = t.category_id
      left join finance_private.obligations o on o.user_id = t.user_id and o.id = t.obligation_id
      where t.user_id = owner_id
        and (view_name <> 'entrusted' or (t.obligation_id = record_id and o.kind = 'entrusted'))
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

create function public.get_entrusted_workspace(arrangement_key uuid default null, page_offset integer default 0)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  data jsonb := public.get_core_workspace('entrusted', arrangement_key, page_offset);
  owner_id uuid := auth.uid();
  today date := (data ->> 'today')::date;
  workspace_date date := (data ->> 'opening_date')::date;
begin
  return data || (
    with arrangements as (
      select o.id, o.counterparty, coalesce(o.notes, t.notes) as notes,
        o.account_id, a.name as account_name, o.opening_outstanding_baisa, o.due_on,
        coalesce(o.original_on, t.effective_on) as receipt_on,
        coalesce(o.original_amount_baisa, o.opening_outstanding_baisa, t.amount_baisa) as initial_amount,
        case when o.opening_outstanding_baisa is not null then workspace_date else t.effective_on end as starts_on,
        t.voided_at is not null as is_voided,
        coalesce((select b.closing_baisa from finance_private.entrusted_closing_balances(o.id) b
          where b.effective_on <= today order by b.effective_on desc limit 1), 0) as outstanding
      from finance_private.obligations o
      join finance_private.financial_accounts a on a.user_id = o.user_id and a.id = o.account_id
      left join lateral (
        select t.effective_on, t.amount_baisa, t.notes, t.voided_at
        from finance_private.financial_transactions t
        where t.user_id = o.user_id and t.obligation_id = o.id and t.kind = 'entrusted_initial'
        order by (t.voided_at is null) desc, t.effective_on desc, t.id desc limit 1
      ) t on true
      where o.user_id = owner_id and o.kind = 'entrusted'
    ), totals as (
      select
        coalesce((select sum((a ->> 'current_baisa')::numeric) from jsonb_array_elements(data -> 'accounts') a), 0) as cash,
        coalesce((select sum(outstanding) from arrangements), 0) as entrusted,
        coalesce((select sum(o.opening_outstanding_baisa) from finance_private.obligations o
          where o.user_id = owner_id and o.kind = 'payable'), 0) as payables,
        coalesce((select sum(s.starting_allocation_baisa) from finance_private.savings_goals s
          where s.user_id = owner_id and not s.is_archived), 0) as allocated
    )
    select jsonb_build_object(
      'arrangements', coalesce((select jsonb_agg(jsonb_build_object(
        'id', a.id, 'counterparty', a.counterparty, 'notes', a.notes, 'account_id', a.account_id,
        'account_name', a.account_name, 'opening_baisa', a.opening_outstanding_baisa::text,
        'initial_baisa', a.initial_amount::text, 'receipt_on', a.receipt_on, 'starts_on', a.starts_on, 'due_on', a.due_on,
        'outstanding_baisa', a.outstanding::text, 'status',
          case when a.is_voided then 'voided' when a.starts_on > today then 'upcoming'
            when a.outstanding = 0 then 'settled' else 'outstanding' end
      ) order by a.counterparty, a.id) from arrangements a
        where arrangement_key is null or a.id = arrangement_key), '[]'::jsonb),
      'cash_baisa', cash::text, 'entrusted_baisa', entrusted::text, 'payables_baisa', payables::text,
      'allocated_baisa', allocated::text,
      'available_baisa', greatest(cash - entrusted - payables - allocated, 0)::text
    )
    from totals
  );
end;
$$;

revoke all on function finance_private.entrusted_closing_balances(uuid),
  finance_private.validate_entrusted_history(uuid, date),
  public.get_entrusted_workspace(uuid, integer), public.save_entrusted_movement(text, uuid, uuid, jsonb, text)
  from public, anon, authenticated, service_role;
grant execute on function finance_private.entrusted_closing_balances(uuid),
  finance_private.validate_entrusted_history(uuid, date),
  public.get_entrusted_workspace(uuid, integer), public.save_entrusted_movement(text, uuid, uuid, jsonb, text)
  to authenticated;
