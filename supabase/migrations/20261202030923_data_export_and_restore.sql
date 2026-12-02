-- Workspace backup v1. Export, preview and replacement share one wire format.
-- The writer runs with purpose-specific grants and remains subject to owner RLS.
create role finance_restore_writer nologin noinherit nosuperuser nobypassrls nocreatedb nocreaterole noreplication;
grant finance_restore_writer to postgres;
grant usage, create on schema finance_private to finance_restore_writer;
grant execute on function finance_private.require_workspace_version(text, bigint) to finance_restore_writer;
grant select (user_id, opening_date, data_version), update (opening_date, data_version)
  on finance_private.profiles to finance_restore_writer;

-- SQL-standard bodies bind function references at creation. The restore role
-- can resolve the verified subject without USAGE on the managed auth schema.
create function finance_private.backup_subject()
returns uuid language sql stable security invoker set search_path = ''
begin atomic
  select case when auth.jwt() ->> 'role' = 'authenticated'
    and auth.jwt() -> 'app_metadata' ->> 'provider' = 'google'
    and auth.jwt() ->> 'is_anonymous' = 'false'
    and auth.jwt() -> 'amr' @> '[{"method":"oauth"}]'::jsonb
    then auth.uid() end;
end;
revoke all on function finance_private.backup_subject() from public, anon, authenticated, service_role;
grant execute on function finance_private.backup_subject() to authenticated, finance_restore_writer;

create policy profiles_restore_own on finance_private.profiles for all to finance_restore_writer
  using (user_id = (select finance_private.backup_subject()))
  with check (user_id = (select finance_private.backup_subject())
    and opening_date is not null and isfinite(opening_date) and data_version > 0);

do $$
declare
  relation text;
begin
  foreach relation in array array['financial_accounts', 'categories', 'obligations', 'savings_goals', 'budgets', 'budget_category_limits', 'financial_transactions', 'transaction_revisions'] loop
    execute format('grant select, insert, delete on finance_private.%I to finance_restore_writer', relation);
    execute format('create policy restore_own on finance_private.%I for all to finance_restore_writer
      using (user_id = (select finance_private.backup_subject()))
      with check (user_id = (select finance_private.backup_subject()))', relation);
  end loop;
end;
$$;

-- One private staging slot per user keeps abandoned uploads bounded. The browser
-- gets a signed upload capability for this path without receiving the session JWT.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('workspace-restore', 'workspace-restore', false, 16777216, array['application/json']);
create policy workspace_restore_read_own on storage.objects for select to authenticated
  using (bucket_id = 'workspace-restore' and name = ((select auth.uid())::text || '/restore.json')
    and (select finance_private.is_google_session()));
create policy workspace_restore_insert_own on storage.objects for insert to authenticated
  with check (bucket_id = 'workspace-restore' and name = ((select auth.uid())::text || '/restore.json')
    and (select finance_private.is_google_session()));
create policy workspace_restore_delete_own on storage.objects for delete to authenticated
  using (bucket_id = 'workspace-restore' and name = ((select auth.uid())::text || '/restore.json')
    and (select finance_private.is_google_session()));

create function finance_private.backup_record(record_json jsonb)
returns jsonb language sql immutable security invoker set search_path = ''
as $$
  select jsonb_object_agg(key, case when right(key, 6) = '_baisa' and jsonb_typeof(value) = 'number'
    then to_jsonb(value #>> '{}') else value end)
  from jsonb_each(record_json) where key <> 'user_id';
$$;

create function public.export_workspace_backup()
returns jsonb language plpgsql stable security invoker set search_path = '' set timezone = 'UTC'
as $$
declare
  owner_id uuid := finance_private.backup_subject();
  opening_on date;
begin
  if owner_id is null then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select opening_date into opening_on from finance_private.profiles where user_id = owner_id;
  return jsonb_build_object('format_version', 1, 'opening_date', opening_on,
    'financial_accounts', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from finance_private.financial_accounts r where r.user_id = owner_id), '[]'::jsonb),
    'categories', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from finance_private.categories r where r.user_id = owner_id), '[]'::jsonb),
    'obligations', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from finance_private.obligations r where r.user_id = owner_id), '[]'::jsonb),
    'savings_goals', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from finance_private.savings_goals r where r.user_id = owner_id), '[]'::jsonb),
    'budgets', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.month_start)
      from finance_private.budgets r where r.user_id = owner_id), '[]'::jsonb),
    'budget_category_limits', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.month_start, r.category_id)
      from finance_private.budget_category_limits r where r.user_id = owner_id), '[]'::jsonb),
    'financial_transactions', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from finance_private.financial_transactions r where r.user_id = owner_id), '[]'::jsonb),
    'transaction_revisions', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from finance_private.transaction_revisions r where r.user_id = owner_id), '[]'::jsonb)
  );
end;
$$;

create function finance_private.backup_row_matches(row_data jsonb, field_types jsonb, optional_types jsonb default '{}')
returns boolean language plpgsql immutable security invoker set search_path = ''
as $$
declare
  field_name text;
  field_type text;
  field_value jsonb;
  scalar text;
begin
  if jsonb_typeof(row_data) is distinct from 'object' or not row_data ?& array(select jsonb_object_keys(field_types)) then
    return false;
  end if;
  for field_name, field_value in select key, value from jsonb_each(row_data) loop
    field_type := coalesce(field_types ->> field_name, optional_types ->> field_name);
    if field_type is null then return false; end if;
    if field_value = 'null'::jsonb and right(field_type, 1) = '?' then continue; end if;
    field_type := rtrim(field_type, '?');
    if field_type = 'boolean' then
      if jsonb_typeof(field_value) <> 'boolean' then return false; end if;
      continue;
    end if;
    if field_type = 'snapshot' then
      if not finance_private.backup_row_matches(field_value, '{"id":"id","kind":"transactionKind","amount_baisa":"positive","effective_on":"date","description":"nonblank","notes":"text?","source_account_id":"id?","destination_account_id":"id?","category_id":"id?","obligation_id":"id?","goal_id":"id?","voided_at":"timestamp?"}'::jsonb,
        '{"counterparty":"nonblank?","due_on":"date?"}'::jsonb) then return false; end if;
      continue;
    end if;
    if jsonb_typeof(field_value) <> 'string' then return false; end if;
    scalar := field_value #>> '{}';
    if not (case field_type
      when 'id' then scalar ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      when 'date' then scalar ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and left(scalar, 4) <> '0000'
        and pg_input_is_valid(scalar, 'date')
      when 'timestamp' then scalar ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$'
        and left(scalar, 4) <> '0000' and pg_input_is_valid(scalar, 'timestamp with time zone')
      when 'amount' then scalar ~ '^(0|[1-9][0-9]{0,18})$' and pg_input_is_valid(scalar, 'bigint')
      when 'positive' then scalar ~ '^[1-9][0-9]{0,18}$' and pg_input_is_valid(scalar, 'bigint')
      when 'nonblank' then scalar ~ '[^[:space:]]'
      when 'text' then true
      when 'accountType' then scalar in ('bank','cash','e_wallet','other')
      when 'categoryKind' then scalar in ('income','expense')
      when 'obligationKind' then scalar in ('entrusted','receivable','payable')
      when 'revisionAction' then scalar in ('edit','void')
      when 'transactionKind' then scalar in ('income','expense','transfer','entrusted_initial','entrusted_top_up',
        'entrusted_use','entrusted_return','principal_lent','principal_collected','principal_borrowed',
        'principal_repaid','savings_allocate','savings_release')
      else false end) then
      return false;
    end if;
  end loop;
  return true;
end;
$$;

create function finance_private.normalize_workspace_backup(payload jsonb)
returns jsonb language plpgsql stable security invoker set search_path = '' set timezone = 'UTC'
as $$
declare
  fields jsonb := jsonb_build_object(
    'financial_accounts', '{"id":"id","name":"nonblank","account_type":"accountType","opening_date":"date","opening_amount_baisa":"amount","created_at":"timestamp","deactivated_on":"date?"}'::jsonb,
    'categories', '{"id":"id","name":"nonblank","kind":"categoryKind","is_archived":"boolean"}'::jsonb,
    'obligations', '{"id":"id","kind":"obligationKind","counterparty":"nonblank","account_id":"id?","opening_outstanding_baisa":"amount?","original_amount_baisa":"positive?","original_on":"date?","due_on":"date?","notes":"text?"}'::jsonb,
    'savings_goals', '{"id":"id","name":"nonblank","starting_allocation_baisa":"amount","target_baisa":"positive?","target_on":"date?","is_archived":"boolean","started_on":"date?"}'::jsonb,
    'budgets', '{"month_start":"date","overall_limit_baisa":"amount?"}'::jsonb,
    'budget_category_limits', '{"month_start":"date","category_id":"id","limit_baisa":"amount"}'::jsonb,
    'financial_transactions', '{"id":"id","kind":"transactionKind","amount_baisa":"positive","effective_on":"date","description":"nonblank","notes":"text?","source_account_id":"id?","destination_account_id":"id?","category_id":"id?","obligation_id":"id?","goal_id":"id?","voided_at":"timestamp?"}'::jsonb,
    'transaction_revisions', '{"id":"id","transaction_id":"id","action":"revisionAction","changed_at":"timestamp","previous_values":"snapshot"}'::jsonb
  );
  collection text;
  shape jsonb;
begin
  if jsonb_typeof(payload) is distinct from 'object'
    or payload -> 'format_version' is distinct from '1'::jsonb
    or (select count(*) from jsonb_object_keys(payload)) <> 10
    or not finance_private.backup_row_matches(jsonb_build_object('opening_date', payload -> 'opening_date'),
      '{"opening_date":"date"}'::jsonb) then
    raise exception 'Unsupported or invalid workspace backup' using errcode = 'PT422';
  end if;
  for collection, shape in select key, value from jsonb_each(fields) loop
    if jsonb_typeof(payload -> collection) is distinct from 'array' then
      raise exception 'Missing backup collection' using errcode = 'PT422';
    end if;
    if exists (select 1 from jsonb_array_elements(payload -> collection) r
      where not finance_private.backup_row_matches(r, shape)) then
      raise exception 'Invalid backup record' using errcode = 'PT422';
    end if;
  end loop;
  return jsonb_build_object('format_version', 1, 'opening_date', payload -> 'opening_date',
    'financial_accounts', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from jsonb_populate_recordset(null::finance_private.financial_accounts, payload -> 'financial_accounts') r), '[]'::jsonb),
    'categories', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from jsonb_populate_recordset(null::finance_private.categories, payload -> 'categories') r), '[]'::jsonb),
    'obligations', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from jsonb_populate_recordset(null::finance_private.obligations, payload -> 'obligations') r), '[]'::jsonb),
    'savings_goals', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from jsonb_populate_recordset(null::finance_private.savings_goals, payload -> 'savings_goals') r), '[]'::jsonb),
    'budgets', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.month_start)
      from jsonb_populate_recordset(null::finance_private.budgets, payload -> 'budgets') r), '[]'::jsonb),
    'budget_category_limits', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.month_start, r.category_id)
      from jsonb_populate_recordset(null::finance_private.budget_category_limits, payload -> 'budget_category_limits') r), '[]'::jsonb),
    'financial_transactions', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from jsonb_populate_recordset(null::finance_private.financial_transactions, payload -> 'financial_transactions') r), '[]'::jsonb),
    'transaction_revisions', coalesce((select jsonb_agg(finance_private.backup_record(to_jsonb(r)) order by r.id)
      from jsonb_populate_recordset(null::finance_private.transaction_revisions, payload -> 'transaction_revisions') r), '[]'::jsonb)
  );
end;
$$;

-- Validate the replacement as a complete set, without staging financial rows.
-- Opening baselines and signed dated movements form the same end-of-day ledgers
-- used by the position and history RPCs.
create function finance_private.validate_workspace_backup(backup jsonb)
returns void language plpgsql stable security invoker set search_path = ''
as $$
declare
  opening_on date := (backup ->> 'opening_date')::date;
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  issue text;
begin
  with
    accounts as materialized (select * from jsonb_populate_recordset(null::finance_private.financial_accounts, backup -> 'financial_accounts')),
    categories as materialized (select * from jsonb_populate_recordset(null::finance_private.categories, backup -> 'categories')),
    obligations as materialized (select * from jsonb_populate_recordset(null::finance_private.obligations, backup -> 'obligations')),
    goals as materialized (select * from jsonb_populate_recordset(null::finance_private.savings_goals, backup -> 'savings_goals')),
    budgets as materialized (select * from jsonb_populate_recordset(null::finance_private.budgets, backup -> 'budgets')),
    limits as materialized (select * from jsonb_populate_recordset(null::finance_private.budget_category_limits, backup -> 'budget_category_limits')),
    transactions as materialized (select * from jsonb_populate_recordset(null::finance_private.financial_transactions, backup -> 'financial_transactions')),
    revisions as materialized (select * from jsonb_populate_recordset(null::finance_private.transaction_revisions, backup -> 'transaction_revisions')),
    live as materialized (select * from transactions where voided_at is null),
    movement_shapes as (
      select kind, effective_on, source_account_id, destination_account_id, category_id, obligation_id, goal_id from transactions
      union all
      select t.kind, t.effective_on, t.source_account_id, t.destination_account_id, t.category_id, t.obligation_id, t.goal_id
      from revisions r
      cross join lateral jsonb_populate_record(null::finance_private.financial_transactions, r.previous_values) t
    ),
    linked as (
      select m.*, s.opening_date as source_on, d.opening_date as destination_on, c.kind as category_kind,
        o.kind as obligation_kind, coalesce(g.started_on, opening_on) as goal_start, g.id as found_goal
      from movement_shapes m
      left join accounts s on s.id = m.source_account_id
      left join accounts d on d.id = m.destination_account_id
      left join categories c on c.id = m.category_id
      left join obligations o on o.id = m.obligation_id
      left join goals g on g.id = m.goal_id
    ),
    origination as (
      select t.obligation_id, count(*) as history_count,
        (array_agg(t.destination_account_id))[1] as receiving_account,
        min(t.effective_on) filter (where t.voided_at is null) as active_on
      from transactions t where t.kind in ('entrusted_initial','principal_lent','principal_borrowed')
      group by t.obligation_id
    ),
    movements as (
      select 'cash' as ledger, a.id, a.opening_date as movement_on, a.opening_amount_baisa::numeric as delta from accounts a
      union all select 'cash', t.source_account_id, t.effective_on, -t.amount_baisa::numeric from live t where t.source_account_id is not null
      union all select 'cash', t.destination_account_id, t.effective_on, t.amount_baisa::numeric from live t where t.destination_account_id is not null
      union all select 'obligation', o.id, opening_on, o.opening_outstanding_baisa::numeric from obligations o
        where o.opening_outstanding_baisa is not null
      union all select 'obligation', t.obligation_id, t.effective_on, case
        when t.kind in ('entrusted_initial','entrusted_top_up','principal_lent','principal_borrowed') then t.amount_baisa::numeric
        when t.kind = 'transfer' then 0::numeric else -t.amount_baisa::numeric end from live t where t.obligation_id is not null
      union all select 'savings', g.id, coalesce(g.started_on, opening_on), g.starting_allocation_baisa::numeric from goals g
      union all select 'savings', t.goal_id, t.effective_on, case when t.kind = 'savings_allocate' then t.amount_baisa::numeric
        else -t.amount_baisa::numeric end from live t where t.goal_id is not null
    ),
    daily as (
      select ledger, id, movement_on, sum(delta) as delta from movements group by ledger, id, movement_on
    ),
    closing as materialized (
      select ledger, id, movement_on, sum(delta) over (partition by ledger, id order by movement_on) as balance
      from daily
    ),
    violations(message) as (
      select 'Missing or duplicate records' where
        (select count(*) from accounts) < 2
        or exists (select 1 from accounts group by id having count(*) > 1)
        or exists (select 1 from categories group by id having count(*) > 1)
        or exists (select 1 from obligations group by id having count(*) > 1)
        or exists (select 1 from goals group by id having count(*) > 1)
        or exists (select 1 from budgets group by month_start having count(*) > 1)
        or exists (select 1 from limits group by month_start, category_id having count(*) > 1)
        or exists (select 1 from transactions group by id having count(*) > 1)
        or exists (select 1 from revisions group by id having count(*) > 1)
      union all
      select 'Invalid opening or deactivation date' where exists (
        select 1 from accounts a where a.opening_date < opening_on or a.deactivated_on < a.opening_date)
      union all
      select 'Invalid obligation' where exists (
        select 1 from obligations o left join accounts a on a.id = o.account_id
        left join origination r on r.obligation_id = o.id
        where (o.kind = 'entrusted') <> (a.id is not null)
          or (o.account_id is not null and a.id is null)
          or (o.opening_outstanding_baisa is not null and
            (o.original_on > opening_on or (o.kind <> 'entrusted' and o.original_amount_baisa < o.opening_outstanding_baisa)
              or (o.kind = 'entrusted' and a.opening_date <> opening_on) or r.history_count is not null))
          or (o.opening_outstanding_baisa is null and
            (r.history_count is distinct from 1
              or (o.kind = 'entrusted' and r.receiving_account is distinct from o.account_id)
              or (o.kind <> 'entrusted' and (o.original_amount_baisa is not null or o.original_on is not null))))
      )
      union all
      select 'Invalid savings goal baseline' where exists (
        select 1 from goals g where g.started_on is not null
          and (g.started_on < opening_on or g.starting_allocation_baisa <> 0))
      union all
      select 'Opening reservations exceed opening funds' where
        (select coalesce(sum(starting_allocation_baisa),0) from goals where started_on is null) >
        greatest((select coalesce(sum(opening_amount_baisa),0) from accounts where opening_date = opening_on)
          - (select coalesce(sum(opening_outstanding_baisa),0) from obligations where kind <> 'receivable'), 0)
      union all
      select 'Invalid budget or category limit' where
        exists (select 1 from budgets b where extract(day from b.month_start) <> 1)
        or exists (select 1 from limits l left join budgets b on b.month_start = l.month_start
          left join categories c on c.id = l.category_id where b.month_start is null or c.kind is distinct from 'expense')
      union all
      select 'Invalid transaction relationship or date' where exists (
        select 1 from linked m where m.effective_on < opening_on
          or (m.source_account_id is not null and (m.source_on is null or m.effective_on < m.source_on))
          or (m.destination_account_id is not null and (m.destination_on is null or m.effective_on < m.destination_on))
          or not coalesce(case
            when m.kind = 'income' then m.destination_account_id is not null and m.source_account_id is null
              and m.category_kind = 'income' and m.obligation_id is null and m.goal_id is null
            when m.kind = 'expense' then m.source_account_id is not null and m.destination_account_id is null
              and m.category_kind = 'expense' and m.obligation_id is null and m.goal_id is null
            when m.kind = 'transfer' then m.source_account_id <> m.destination_account_id
              and m.category_id is null and m.goal_id is null and (m.obligation_id is null or m.obligation_kind = 'entrusted')
            when m.kind in ('savings_allocate','savings_release') then m.source_account_id is null
              and m.destination_account_id is null and m.category_id is null and m.obligation_id is null
              and m.found_goal is not null and m.effective_on >= m.goal_start
            else m.category_id is null and m.goal_id is null and m.obligation_kind = case
                when m.kind like 'entrusted_%' then 'entrusted'
                when m.kind in ('principal_lent','principal_collected') then 'receivable' else 'payable' end
              and (m.source_account_id is not null) = (m.kind in ('entrusted_use','entrusted_return','principal_lent','principal_repaid'))
              and (m.destination_account_id is not null) = (m.kind in ('entrusted_initial','entrusted_top_up','principal_collected','principal_borrowed'))
            end, false))
      union all
      select 'Invalid before-image relationship' where exists (
        select 1 from revisions r left join transactions t on t.id = r.transaction_id
        where t.id is null or r.previous_values ->> 'id' is distinct from r.transaction_id::text
          or r.previous_values ->> 'voided_at' is not null
          or r.previous_values ->> 'goal_id' is distinct from t.goal_id::text
          or r.previous_values ->> 'obligation_id' is distinct from t.obligation_id::text
      )
      union all
      select 'Void marker does not match revision history' where exists (
        select 1 from transactions t
        left join (select transaction_id, count(*) as total from revisions where action = 'void' group by transaction_id) r
          on r.transaction_id = t.id
        where coalesce(r.total, 0) <> case when t.voided_at is null then 0 else 1 end)
      union all
      select 'Movement precedes obligation' where exists (
        select 1 from live t join obligations o on o.id = t.obligation_id
        left join origination r on r.obligation_id = o.id
        where o.opening_outstanding_baisa is null and (r.active_on is null or t.effective_on < r.active_on))
      union all
      select 'Negative end-of-day balance' where exists (select 1 from closing where balance < 0)
      union all
      select 'Deactivated account has a balance or later movement' where exists (
        select 1 from accounts a where a.deactivated_on is not null and
          (exists (select 1 from closing c where c.ledger = 'cash' and c.id = a.id and c.movement_on > a.deactivated_on)
            or (select c.balance from closing c where c.ledger = 'cash' and c.id = a.id
              and c.movement_on <= a.deactivated_on order by c.movement_on desc limit 1) <> 0))
      union all
      select 'Archived goal has a balance or scheduled movement' where exists (
        select 1 from goals g where g.is_archived and
          (exists (select 1 from live t where t.goal_id = g.id and t.effective_on > today)
            or ((g.started_on is not null or exists (select 1 from live t where t.goal_id = g.id))
              and (select c.balance from closing c where c.ledger = 'savings' and c.id = g.id
                and c.movement_on <= today order by c.movement_on desc limit 1) <> 0)))
    )
  select message into issue from violations limit 1;
  if issue is not null then
    raise exception 'Invalid workspace backup' using errcode = 'PT422', detail = issue;
  end if;
end;
$$;

create function finance_private.backup_summary(backup jsonb)
returns jsonb language sql immutable security invoker set search_path = ''
as $$
  select jsonb_build_object('opening_date', backup -> 'opening_date', 'counts',
    (select jsonb_object_agg(key, jsonb_array_length(value))
      from jsonb_each(backup) where key not in ('opening_date', 'format_version')));
$$;

create function finance_private.backup_digest(backup jsonb, preview_version text)
returns text language sql stable security invoker set search_path = ''
as $$
  select encode(sha256(convert_to(finance_private.backup_subject()::text || ':' || preview_version || ':' || backup::text, 'UTF8')), 'hex');
$$;

create function public.preview_workspace_backup(payload jsonb)
returns jsonb language plpgsql stable security invoker set search_path = ''
as $$
declare
  version bigint;
  candidate jsonb;
begin
  if not finance_private.is_google_session() then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select p.data_version into strict version from finance_private.profiles p where p.user_id = auth.uid();
  candidate := finance_private.normalize_workspace_backup(payload);
  perform finance_private.validate_workspace_backup(candidate);
  return jsonb_build_object('workspace_version', version::text, 'digest', finance_private.backup_digest(candidate, version::text),
    'current', finance_private.backup_summary(public.export_workspace_backup()), 'incoming', finance_private.backup_summary(candidate));
end;
$$;

create function finance_private.replace_workspace_backup(payload jsonb, expected_version text, preview_digest text, confirmed boolean)
returns jsonb language plpgsql security definer set search_path = '' set timezone = 'UTC'
as $$
declare
  owner_id uuid := finance_private.backup_subject();
  version bigint;
  candidate jsonb;
begin
  if owner_id is null then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  if confirmed is distinct from true or expected_version is null or preview_digest is null then
    raise exception 'Restore confirmation required' using errcode = 'PT422';
  end if;

  -- Setup and all financial mutations take this same profile-row lock.
  select p.data_version into strict version from finance_private.profiles p where p.user_id = owner_id for update;
  candidate := finance_private.normalize_workspace_backup(payload);
  if finance_private.backup_digest(candidate, expected_version) is distinct from preview_digest then
    raise exception 'Backup differs from preview' using errcode = 'PT409';
  end if;
  perform finance_private.validate_workspace_backup(candidate);
  if public.export_workspace_backup() = candidate then
    return jsonb_build_object('workspace_version', version::text, 'already_restored', true);
  end if;
  perform finance_private.require_workspace_version(expected_version, version);

  delete from finance_private.transaction_revisions where user_id = owner_id;
  delete from finance_private.financial_transactions where user_id = owner_id;
  delete from finance_private.budget_category_limits where user_id = owner_id;
  delete from finance_private.obligations where user_id = owner_id;
  delete from finance_private.budgets where user_id = owner_id;
  delete from finance_private.savings_goals where user_id = owner_id;
  delete from finance_private.categories where user_id = owner_id;
  delete from finance_private.financial_accounts where user_id = owner_id;

  insert into finance_private.financial_accounts (user_id, id, name, account_type, opening_date, opening_amount_baisa, created_at, deactivated_on)
    select owner_id, r.id, r.name, r.account_type, r.opening_date, r.opening_amount_baisa, r.created_at, r.deactivated_on
    from jsonb_populate_recordset(null::finance_private.financial_accounts, candidate -> 'financial_accounts') r;
  insert into finance_private.categories (user_id, id, name, kind, is_archived)
    select owner_id, r.id, r.name, r.kind, r.is_archived
    from jsonb_populate_recordset(null::finance_private.categories, candidate -> 'categories') r;
  insert into finance_private.obligations (user_id, id, kind, counterparty, account_id, opening_outstanding_baisa, original_amount_baisa, original_on, due_on, notes)
    select owner_id, r.id, r.kind, r.counterparty, r.account_id, r.opening_outstanding_baisa, r.original_amount_baisa, r.original_on, r.due_on, r.notes
    from jsonb_populate_recordset(null::finance_private.obligations, candidate -> 'obligations') r;
  insert into finance_private.savings_goals (user_id, id, name, starting_allocation_baisa, target_baisa, target_on, is_archived, started_on)
    select owner_id, r.id, r.name, r.starting_allocation_baisa, r.target_baisa, r.target_on, r.is_archived, r.started_on
    from jsonb_populate_recordset(null::finance_private.savings_goals, candidate -> 'savings_goals') r;
  insert into finance_private.budgets (user_id, month_start, overall_limit_baisa)
    select owner_id, r.month_start, r.overall_limit_baisa
    from jsonb_populate_recordset(null::finance_private.budgets, candidate -> 'budgets') r;
  insert into finance_private.budget_category_limits (user_id, month_start, category_id, limit_baisa)
    select owner_id, r.month_start, r.category_id, r.limit_baisa
    from jsonb_populate_recordset(null::finance_private.budget_category_limits, candidate -> 'budget_category_limits') r;
  insert into finance_private.financial_transactions (user_id, id, kind, amount_baisa, effective_on, description, notes, source_account_id, destination_account_id, category_id, obligation_id, goal_id, voided_at)
    select owner_id, r.id, r.kind, r.amount_baisa, r.effective_on, r.description, r.notes, r.source_account_id, r.destination_account_id, r.category_id, r.obligation_id, r.goal_id, r.voided_at
    from jsonb_populate_recordset(null::finance_private.financial_transactions, candidate -> 'financial_transactions') r;
  insert into finance_private.transaction_revisions (user_id, id, transaction_id, action, changed_at, previous_values)
    select owner_id, r.id, r.transaction_id, r.action, r.changed_at, r.previous_values
    from jsonb_populate_recordset(null::finance_private.transaction_revisions, candidate -> 'transaction_revisions') r;
  update finance_private.profiles set opening_date = (candidate ->> 'opening_date')::date, data_version = version + 1
    where user_id = owner_id;
  return jsonb_build_object('workspace_version', (version + 1)::text, 'already_restored', false);
exception
  when unique_violation then
    -- A cross-owner UUID collision must never disclose the other row.
    raise exception 'Conflicting backup record' using errcode = 'PT409';
end;
$$;

alter function finance_private.replace_workspace_backup(jsonb, text, text, boolean) owner to finance_restore_writer;

create function public.restore_workspace_backup(payload jsonb, expected_version text, preview_digest text, confirmed boolean)
returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  result jsonb := finance_private.replace_workspace_backup(payload, expected_version, preview_digest, confirmed);
  owner_id uuid := auth.uid();
  opening_on date := (payload ->> 'opening_date')::date;
begin
  if (result ->> 'already_restored')::boolean then return result; end if;

  -- Reconcile persisted rows with the regular ledger validators while still
  -- inside the restore transaction, using the caller's ordinary read grants.
  perform finance_private.validate_account_history(a.id, a.opening_date)
    from finance_private.financial_accounts a where a.user_id = owner_id;
  perform finance_private.validate_entrusted_history(o.id, opening_on)
    from finance_private.obligations o where o.user_id = owner_id and o.kind = 'entrusted';
  perform finance_private.validate_principal_history(o.id, opening_on)
    from finance_private.obligations o where o.user_id = owner_id and o.kind <> 'entrusted';
  if exists (select 1 from finance_private.savings_goals g
    cross join lateral finance_private.savings_closing_balances(g.id) b
    where g.user_id = owner_id and b.closing_baisa < 0) then
    raise exception 'Restored savings history does not reconcile' using errcode = 'PT422';
  end if;
  return result;
end;
$$;

revoke all on function finance_private.backup_record(jsonb), finance_private.backup_row_matches(jsonb, jsonb, jsonb),
  finance_private.normalize_workspace_backup(jsonb), finance_private.validate_workspace_backup(jsonb),
  finance_private.backup_summary(jsonb), finance_private.backup_digest(jsonb, text),
  finance_private.replace_workspace_backup(jsonb, text, text, boolean),
  public.export_workspace_backup(), public.preview_workspace_backup(jsonb),
  public.restore_workspace_backup(jsonb, text, text, boolean)
  from public, anon, authenticated, service_role;

grant execute on function finance_private.backup_record(jsonb), finance_private.backup_row_matches(jsonb, jsonb, jsonb),
  finance_private.normalize_workspace_backup(jsonb), finance_private.validate_workspace_backup(jsonb),
  finance_private.backup_digest(jsonb, text), public.export_workspace_backup() to authenticated, finance_restore_writer;
grant execute on function finance_private.backup_summary(jsonb),
  finance_private.replace_workspace_backup(jsonb, text, text, boolean),
  public.preview_workspace_backup(jsonb), public.restore_workspace_backup(jsonb, text, text, boolean) to authenticated;

revoke create on schema finance_private from finance_restore_writer;
revoke finance_restore_writer from postgres;
