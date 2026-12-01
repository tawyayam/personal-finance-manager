alter table finance_private.financial_transactions
  drop constraint financial_transaction_shape,
  add constraint financial_transaction_shape check (
    goal_id is null and (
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
    )
  );

create unique index transactions_one_principal_origination_idx
  on finance_private.financial_transactions (user_id, obligation_id)
  where kind in ('principal_lent', 'principal_borrowed') and voided_at is null;

-- A zero correction retains the opening record without creating a ledger entry.
alter table finance_private.obligations
  drop constraint obligations_opening_outstanding_baisa_check,
  add constraint obligations_opening_outstanding_baisa_check check (opening_outstanding_baisa >= 0);

grant update (counterparty, due_on, original_amount_baisa, original_on) on finance_private.obligations to authenticated;

create function finance_private.principal_closing_balances(arrangement_key uuid)
returns table (effective_on date, closing_baisa numeric)
language sql
stable
security invoker
set search_path = ''
as $$
  with owned as (
    select o.id, o.user_id, o.kind, o.opening_outstanding_baisa, p.opening_date
    from finance_private.obligations o
    join finance_private.profiles p on p.user_id = o.user_id
    where o.user_id = auth.uid() and o.id = arrangement_key and o.kind in ('receivable', 'payable')
  ), movements as (
    select o.opening_date as effective_on, o.opening_outstanding_baisa::numeric as delta
    from owned o where o.opening_outstanding_baisa is not null
    union all
    select t.effective_on, case when t.kind in ('principal_lent', 'principal_borrowed')
      then t.amount_baisa::numeric else -t.amount_baisa::numeric end
    from owned o
    join finance_private.financial_transactions t on t.user_id = o.user_id and t.obligation_id = o.id
    where t.voided_at is null
      and ((o.kind = 'receivable' and t.kind in ('principal_lent', 'principal_collected'))
        or (o.kind = 'payable' and t.kind in ('principal_borrowed', 'principal_repaid')))
  ), daily as (
    select m.effective_on, sum(m.delta) as delta from movements m group by m.effective_on
  )
  select d.effective_on, sum(d.delta) over (order by d.effective_on)
  from daily d;
$$;

create function finance_private.validate_principal_history(arrangement_key uuid, from_on date)
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  starts_on date;
  invalid_on date;
  person text;
begin
  select o.counterparty, case
    when o.opening_outstanding_baisa is not null then p.opening_date
    else (
      select t.effective_on from finance_private.financial_transactions t
      where t.user_id = o.user_id and t.obligation_id = o.id and t.voided_at is null
        and t.kind = case o.kind when 'receivable' then 'principal_lent' else 'principal_borrowed' end
    ) end
  into strict person, starts_on from finance_private.obligations o
  join finance_private.profiles p on p.user_id = o.user_id
  where o.user_id = auth.uid() and o.id = arrangement_key and o.kind in ('receivable', 'payable');

  select min(t.effective_on) into invalid_on from finance_private.financial_transactions t
  where t.user_id = auth.uid() and t.obligation_id = arrangement_key and t.voided_at is null
    and (starts_on is null or t.effective_on < starts_on);
  if invalid_on is not null then
    raise exception 'Principal movement precedes its opening record or origination' using errcode = 'P7001',
      detail = jsonb_build_object('counterparty', person, 'date', invalid_on)::text;
  end if;

  select min(b.effective_on) into invalid_on from finance_private.principal_closing_balances(arrangement_key) b
  where b.effective_on >= from_on and b.closing_baisa < 0;
  if invalid_on is not null then
    raise exception 'Principal repayment exceeds outstanding principal' using errcode = 'P7002',
      detail = jsonb_build_object('counterparty', person, 'date', invalid_on)::text;
  end if;
end;
$$;

create function finance_private.current_financial_position(as_of date, accounts jsonb)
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
      coalesce((select sum((a ->> 'current_baisa')::numeric) from jsonb_array_elements(accounts) a), 0) as cash,
      coalesce(sum(balance) filter (where kind = 'receivable'), 0) as receivables,
      coalesce(sum(balance) filter (where kind = 'payable'), 0) as payables,
      coalesce(sum(balance) filter (where kind = 'entrusted'), 0) as entrusted,
      coalesce((select sum(s.starting_allocation_baisa) from finance_private.savings_goals s
        where s.user_id = auth.uid() and not s.is_archived), 0) as allocated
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

create function public.save_principal_movement(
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
  if view_name is null or view_name not in ('accounts', 'account', 'categories', 'transactions', 'transaction', 'entrusted', 'receivable', 'payable')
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

  if view_name in ('account', 'transactions', 'transaction', 'entrusted', 'receivable', 'payable') then
    with items as (
      select t.*, s.name as source_name, d.name as destination_name, c.name as category_name, o.counterparty as obligation_owner
      from finance_private.financial_transactions t
      left join finance_private.financial_accounts s on s.user_id = t.user_id and s.id = t.source_account_id
      left join finance_private.financial_accounts d on d.user_id = t.user_id and d.id = t.destination_account_id
      left join finance_private.categories c on c.user_id = t.user_id and c.id = t.category_id
      left join finance_private.obligations o on o.user_id = t.user_id and o.id = t.obligation_id
      where t.user_id = owner_id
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

create or replace function public.get_entrusted_workspace(arrangement_key uuid default null, page_offset integer default 0)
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
  return data || finance_private.current_financial_position(today, data -> 'accounts') || (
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
        where arrangement_key is null or a.id = arrangement_key), '[]'::jsonb)
    )
  );
end;
$$;

create function public.get_principal_workspace(
  direction text, arrangement_key uuid default null, page_offset integer default 0
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  data jsonb;
  today date;
  workspace_date date;
  origination_kind text;
  repayment_kind text;
begin
  if direction is null or direction not in ('receivable', 'payable') then
    raise exception 'Invalid principal direction' using errcode = '22023';
  end if;
  data := public.get_core_workspace(direction, arrangement_key, page_offset);
  today := (data ->> 'today')::date;
  workspace_date := (data ->> 'opening_date')::date;
  origination_kind := case direction when 'receivable' then 'principal_lent' else 'principal_borrowed' end;
  repayment_kind := case direction when 'receivable' then 'principal_collected' else 'principal_repaid' end;
  return data || finance_private.current_financial_position(today, data -> 'accounts') || (
    with arrangements as (
      select o.id, o.counterparty, coalesce(o.notes, t.notes) as notes, o.due_on,
        o.opening_outstanding_baisa as opening,
        coalesce(o.original_amount_baisa, t.amount_baisa) as original,
        coalesce(o.original_on, t.effective_on) as original_on,
        case when o.opening_outstanding_baisa is not null then workspace_date else t.effective_on end as starts_on,
        t.voided_at is not null as is_voided,
        coalesce((select b.closing_baisa from finance_private.principal_closing_balances(o.id) b
          where b.effective_on <= today order by b.effective_on desc limit 1), 0) as outstanding,
        coalesce((select sum(r.amount_baisa) from finance_private.financial_transactions r
          where r.user_id = o.user_id and r.obligation_id = o.id and r.kind = repayment_kind
            and r.voided_at is null and r.effective_on <= today), 0) as repaid
      from finance_private.obligations o
      left join lateral (
        select t.effective_on, t.amount_baisa, t.notes, t.voided_at
        from finance_private.financial_transactions t
        where t.user_id = o.user_id and t.obligation_id = o.id and t.kind = origination_kind
        order by (t.voided_at is null) desc, t.effective_on desc, t.id desc limit 1
      ) t on true
      where o.user_id = auth.uid() and o.kind = direction
        and (arrangement_key is null or o.id = arrangement_key)
    )
    select jsonb_build_object('arrangements', coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'counterparty', a.counterparty, 'notes', a.notes, 'due_on', a.due_on,
      'opening_baisa', a.opening::text, 'original_baisa', a.original::text, 'original_on', a.original_on,
      'starts_on', a.starts_on, 'outstanding_baisa', a.outstanding::text, 'repaid_baisa', a.repaid::text,
      'repaid_total_baisa', (case when a.opening is null then a.repaid
        else a.original - a.opening + a.repaid end)::text,
      'status', case when a.is_voided then 'voided' when a.starts_on > today then 'upcoming'
        when a.outstanding = 0 then 'settled' else 'outstanding' end
    ) order by (a.outstanding > 0) desc, a.counterparty, a.id), '[]'::jsonb))
    from arrangements a
  );
end;
$$;

revoke all on function finance_private.principal_closing_balances(uuid),
  finance_private.validate_principal_history(uuid, date),
  finance_private.current_financial_position(date, jsonb),
  public.get_principal_workspace(text, uuid, integer),
  public.save_principal_movement(text, text, uuid, uuid, jsonb, text)
from public, anon, authenticated, service_role;
grant execute on function finance_private.principal_closing_balances(uuid),
  finance_private.validate_principal_history(uuid, date),
  finance_private.current_financial_position(date, jsonb),
  public.get_principal_workspace(text, uuid, integer),
  public.save_principal_movement(text, text, uuid, uuid, jsonb, text)
to authenticated;
