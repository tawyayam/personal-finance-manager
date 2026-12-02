-- Remove per-field PL/pgSQL calls and avoid serializing the existing workspace
-- just to count its rows in preview. Validation and the wire format are unchanged.
create or replace function finance_private.backup_row_matches(row_data jsonb, field_types jsonb, optional_types jsonb default '{}')
returns boolean language sql immutable security invoker set search_path = ''
as $$
  select case
    when jsonb_typeof(row_data) is distinct from 'object'
      or not row_data ?& array(select jsonb_object_keys(field_types)) then false
    else not exists (
      select 1 from jsonb_each(row_data) as field(key, value)
      cross join lateral (values (coalesce(field_types ->> field.key, optional_types ->> field.key))) as expected(field_type)
      cross join lateral (values (field.value #>> '{}')) as extracted(scalar)
      where not coalesce(case
        when expected.field_type is null then false
        when field.value = 'null'::jsonb then right(expected.field_type, 1) = '?'
        when expected.field_type = 'boolean' then jsonb_typeof(field.value) = 'boolean'
        when expected.field_type = 'snapshot' then finance_private.backup_row_matches(field.value,
          '{"id":"id","kind":"transactionKind","amount_baisa":"positive","effective_on":"date","description":"nonblank","notes":"text?","source_account_id":"id?","destination_account_id":"id?","category_id":"id?","obligation_id":"id?","goal_id":"id?","voided_at":"timestamp?"}'::jsonb,
          '{"counterparty":"nonblank?","due_on":"date?"}'::jsonb)
        when jsonb_typeof(field.value) <> 'string' then false
        else case rtrim(expected.field_type, '?')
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
          else false end
        end, false)
    ) end;
$$;

create or replace function finance_private.normalize_workspace_backup(payload jsonb)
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
  -- UUIDs and amounts were already checked for canonical spelling. Preserve
  -- the before-images as supplied and normalize only top-level timestamps.
  return jsonb_build_object('format_version', 1, 'opening_date', payload -> 'opening_date',
    'financial_accounts', coalesce((select jsonb_agg(case when r ->> 'created_at' is null then r
      else jsonb_set(r, '{created_at}', to_jsonb((r ->> 'created_at')::timestamptz), false) end order by r ->> 'id' collate "C")
      from jsonb_array_elements(payload -> 'financial_accounts') r), '[]'::jsonb),
    'categories', coalesce((select jsonb_agg(r order by r ->> 'id' collate "C")
      from jsonb_array_elements(payload -> 'categories') r), '[]'::jsonb),
    'obligations', coalesce((select jsonb_agg(r order by r ->> 'id' collate "C")
      from jsonb_array_elements(payload -> 'obligations') r), '[]'::jsonb),
    'savings_goals', coalesce((select jsonb_agg(r order by r ->> 'id' collate "C")
      from jsonb_array_elements(payload -> 'savings_goals') r), '[]'::jsonb),
    'budgets', coalesce((select jsonb_agg(r order by r ->> 'month_start' collate "C")
      from jsonb_array_elements(payload -> 'budgets') r), '[]'::jsonb),
    'budget_category_limits', coalesce((select jsonb_agg(r order by r ->> 'month_start' collate "C", r ->> 'category_id' collate "C")
      from jsonb_array_elements(payload -> 'budget_category_limits') r), '[]'::jsonb),
    'financial_transactions', coalesce((select jsonb_agg(case when r ->> 'voided_at' is null then r
      else jsonb_set(r, '{voided_at}', to_jsonb((r ->> 'voided_at')::timestamptz), false) end order by r ->> 'id' collate "C")
      from jsonb_array_elements(payload -> 'financial_transactions') r), '[]'::jsonb),
    'transaction_revisions', coalesce((select jsonb_agg(case when r ->> 'changed_at' is null then r
      else jsonb_set(r, '{changed_at}', to_jsonb((r ->> 'changed_at')::timestamptz), false) end order by r ->> 'id' collate "C")
      from jsonb_array_elements(payload -> 'transaction_revisions') r), '[]'::jsonb)
  );
end;
$$;

create or replace function public.preview_workspace_backup(payload jsonb)
returns jsonb language plpgsql stable security invoker set search_path = '' set statement_timeout = '45s'
as $$
declare
  owner_id uuid := finance_private.backup_subject();
  version bigint;
  opening_on date;
  candidate jsonb;
  current_counts jsonb;
begin
  if owner_id is null then
    raise exception 'Google authentication required' using errcode = '42501';
  end if;
  select p.data_version, p.opening_date into strict version, opening_on
    from finance_private.profiles p where p.user_id = owner_id;
  candidate := finance_private.normalize_workspace_backup(payload);
  perform finance_private.validate_workspace_backup(candidate);
  current_counts := jsonb_build_object(
    'financial_accounts', (select count(*) from finance_private.financial_accounts where user_id = owner_id),
    'categories', (select count(*) from finance_private.categories where user_id = owner_id),
    'obligations', (select count(*) from finance_private.obligations where user_id = owner_id),
    'savings_goals', (select count(*) from finance_private.savings_goals where user_id = owner_id),
    'budgets', (select count(*) from finance_private.budgets where user_id = owner_id),
    'budget_category_limits', (select count(*) from finance_private.budget_category_limits where user_id = owner_id),
    'financial_transactions', (select count(*) from finance_private.financial_transactions where user_id = owner_id),
    'transaction_revisions', (select count(*) from finance_private.transaction_revisions where user_id = owner_id)
  );
  return jsonb_build_object('workspace_version', version::text, 'digest', finance_private.backup_digest(candidate, version::text),
    'current', jsonb_build_object('opening_date', opening_on, 'counts', current_counts),
    'incoming', finance_private.backup_summary(candidate));
end;
$$;

notify pgrst, 'reload schema';
