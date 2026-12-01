create function finance_private.setup_baisa(value jsonb)
returns bigint
language plpgsql
immutable
strict
security invoker
set search_path = ''
as $$
begin
  if jsonb_typeof(value) <> 'string' or (value #>> '{}') !~ '^[0-9]{1,19}$' then
    raise exception 'Invalid baisa amount' using errcode = '22023';
  end if;
  return (value #>> '{}')::bigint;
end;
$$;

create function finance_private.setup_date(value jsonb)
returns date
language plpgsql
immutable
strict
security invoker
set search_path = ''
as $$
begin
  if jsonb_typeof(value) <> 'string' or (value #>> '{}') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    raise exception 'Invalid opening date or record date' using errcode = '22023';
  end if;
  return (value #>> '{}')::date;
end;
$$;

create function finance_private.setup_text(value jsonb)
returns text
language plpgsql
immutable
strict
security invoker
set search_path = ''
as $$
begin
  if jsonb_typeof(value) <> 'string' then
    raise exception 'Invalid opening record text' using errcode = '22023';
  end if;
  -- Match the ECMAScript whitespace trimmed by the setup form, including NBSP and BOM.
  return nullif(btrim(value #>> '{}',
    U&'\0009\000A\000B\000C\000D\0020\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF'), '');
end;
$$;

revoke all on function finance_private.setup_baisa(jsonb), finance_private.setup_date(jsonb),
  finance_private.setup_text(jsonb) from public, anon, authenticated, service_role;
grant execute on function finance_private.setup_baisa(jsonb), finance_private.setup_date(jsonb),
  finance_private.setup_text(jsonb) to authenticated;

create function public.get_workspace_setup(include_records boolean default false)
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
      from finance_private.financial_accounts where user_id = owner_id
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
        from finance_private.categories where user_id = owner_id), '[]'::jsonb),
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

create function public.finalize_workspace_setup(payload jsonb, expected_version text)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  current_opening_date date;
  current_version bigint;
  workspace_date date;
  item jsonb;
  row_index integer := 0;
  account_index integer;
  account finance_private.financial_accounts;
  obligation finance_private.obligations;
  saving finance_private.savings_goals;
  accounts finance_private.financial_accounts[] := '{}';
  obligations finance_private.obligations[] := '{}';
  savings finance_private.savings_goals[] := '{}';
  cash numeric := 0;
  liabilities numeric := 0;
  allocated numeric := 0;
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;

  select opening_date, data_version into strict current_opening_date, current_version
    from finance_private.profiles where user_id = owner_id for update;

  if current_opening_date is not null then
    return public.get_workspace_setup(true) || '{"already_finalized":true}'::jsonb;
  end if;
  if expected_version is distinct from current_version::text then
    raise exception 'Workspace version is stale' using errcode = 'PT409';
  end if;

  if jsonb_typeof(payload) is distinct from 'object'
    or jsonb_typeof(payload -> 'accounts') is distinct from 'array'
    or jsonb_typeof(payload -> 'obligations') is distinct from 'array'
    or jsonb_typeof(payload -> 'savings') is distinct from 'array' then
    raise exception 'Invalid setup payload' using errcode = '22023';
  end if;

  workspace_date := finance_private.setup_date(payload -> 'opening_date');
  if workspace_date is null or jsonb_array_length(payload -> 'accounts') < 2 then
    raise exception 'An opening date and both default bank balances are required' using errcode = '22023';
  end if;

  -- Account references are one-based offsets in this payload. Stored IDs are generated here.
  for item in select value from jsonb_array_elements(payload -> 'accounts') loop
    row_index := row_index + 1;
    account.id := gen_random_uuid();
    account.name := finance_private.setup_text(item -> 'name');
    account.account_type := finance_private.setup_text(item -> 'account_type');
    account.opening_amount_baisa := finance_private.setup_baisa(item -> 'amount_baisa');
    if account.name is null or account.opening_amount_baisa is null
      or account.account_type is null or account.account_type not in ('bank', 'cash', 'e_wallet', 'other')
      or (row_index = 1 and (account.name <> 'Bank Nizwa' or account.account_type <> 'bank'))
      or (row_index = 2 and (account.name <> 'Bank Muscat' or account.account_type <> 'bank')) then
      raise exception 'Invalid opening account' using errcode = '22023';
    end if;
    accounts := array_append(accounts, account);
    cash := cash + account.opening_amount_baisa;
  end loop;

  for item in select value from jsonb_array_elements(payload -> 'obligations') loop
    obligation.kind := finance_private.setup_text(item -> 'kind');
    obligation.counterparty := finance_private.setup_text(item -> 'counterparty');
    obligation.opening_outstanding_baisa := finance_private.setup_baisa(item -> 'amount_baisa');
    obligation.original_amount_baisa := finance_private.setup_baisa(nullif(item -> 'original_amount_baisa', 'null'));
    obligation.original_on := finance_private.setup_date(nullif(item -> 'original_on', 'null'));
    obligation.due_on := finance_private.setup_date(nullif(item -> 'due_on', 'null'));
    obligation.notes := finance_private.setup_text(nullif(item -> 'notes', 'null'));
    obligation.account_id := null;

    if obligation.kind is null or obligation.kind not in ('entrusted', 'receivable', 'payable')
      or obligation.counterparty is null
      or obligation.opening_outstanding_baisa is null or obligation.opening_outstanding_baisa <= 0
      or obligation.original_on > workspace_date
      or obligation.original_amount_baisa <= 0
      or (obligation.kind <> 'entrusted' and obligation.original_amount_baisa < obligation.opening_outstanding_baisa) then
      raise exception 'Invalid opening obligation' using errcode = '22023';
    end if;

    if obligation.kind = 'entrusted' then
      if jsonb_typeof(item -> 'account_index') is distinct from 'number'
        or (item ->> 'account_index') !~ '^[1-9][0-9]{0,9}$' then
        raise exception 'Entrusted money requires an opening account' using errcode = '22023';
      end if;
      account_index := (item ->> 'account_index')::integer;
      if account_index > cardinality(accounts) then
        raise exception 'Entrusted account is not in this setup' using errcode = '22023';
      end if;
      obligation.account_id := (accounts[account_index]).id;
    elsif nullif(item -> 'account_index', 'null') is not null then
      raise exception 'Unexpected account for opening loan' using errcode = '22023';
    end if;

    if obligation.kind <> 'receivable' then
      liabilities := liabilities + obligation.opening_outstanding_baisa;
    end if;
    obligations := array_append(obligations, obligation);
  end loop;

  for item in select value from jsonb_array_elements(payload -> 'savings') loop
    saving.name := finance_private.setup_text(item -> 'name');
    saving.starting_allocation_baisa := finance_private.setup_baisa(item -> 'amount_baisa');
    saving.target_baisa := finance_private.setup_baisa(nullif(item -> 'target_baisa', 'null'));
    saving.target_on := finance_private.setup_date(nullif(item -> 'target_on', 'null'));
    if saving.name is null or saving.starting_allocation_baisa is null or saving.target_baisa <= 0 then
      raise exception 'Invalid opening savings allocation' using errcode = '22023';
    end if;
    savings := array_append(savings, saving);
    allocated := allocated + saving.starting_allocation_baisa;
  end loop;

  if allocated > greatest(0, cash - liabilities) then
    raise exception 'Initial allocations exceed available funds' using errcode = 'PT422';
  end if;

  insert into finance_private.financial_accounts (id, user_id, name, account_type, opening_date, opening_amount_baisa)
    select a.id, owner_id, a.name, a.account_type, workspace_date, a.opening_amount_baisa from unnest(accounts) a;

  insert into finance_private.categories (user_id, name, kind) values
    (owner_id, 'الراتب', 'income'), (owner_id, 'دخل إضافي', 'income'), (owner_id, 'دخل آخر', 'income'),
    (owner_id, 'السكن', 'expense'), (owner_id, 'الطعام', 'expense'), (owner_id, 'النقل', 'expense'),
    (owner_id, 'الفواتير', 'expense'), (owner_id, 'الصحة', 'expense'), (owner_id, 'مصروفات أخرى', 'expense');

  insert into finance_private.obligations (user_id, kind, counterparty, account_id, opening_outstanding_baisa,
    original_amount_baisa, original_on, due_on, notes)
    select owner_id, o.kind, o.counterparty, o.account_id, o.opening_outstanding_baisa,
      o.original_amount_baisa, o.original_on, o.due_on, o.notes from unnest(obligations) o;

  insert into finance_private.savings_goals (user_id, name, starting_allocation_baisa, target_baisa, target_on)
    select owner_id, s.name, s.starting_allocation_baisa, s.target_baisa, s.target_on from unnest(savings) s;

  update finance_private.profiles set opening_date = workspace_date, data_version = current_version + 1
    where user_id = owner_id;
  return public.get_workspace_setup(true) || '{"already_finalized":false}'::jsonb;
end;
$$;

revoke all on function public.get_workspace_setup(boolean), public.finalize_workspace_setup(jsonb, text)
  from public, anon, authenticated, service_role;
grant execute on function public.get_workspace_setup(boolean), public.finalize_workspace_setup(jsonb, text)
  to authenticated;
