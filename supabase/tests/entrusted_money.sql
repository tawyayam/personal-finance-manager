-- Run as the migration role. Test workspaces and changes roll back.
begin;

create function pg_temp.expect_entrusted_error(
  operation text, arrangement_key uuid, transaction_key uuid, payload jsonb, expected_code text, version text default null
) returns void language plpgsql as $$
begin
  perform public.save_entrusted_movement(operation, arrangement_key, transaction_key, payload,
    coalesce(version, public.get_workspace_setup() ->> 'data_version'));
  raise exception 'Expected % for entrusted %', expected_code, operation;
exception when others then
  if sqlstate <> expected_code then raise; end if;
end;
$$;
grant execute on function pg_temp.expect_entrusted_error(text, uuid, uuid, jsonb, text, text) to authenticated;

do $$
declare
  owner_a uuid := gen_random_uuid();
  owner_b uuid := gen_random_uuid();
  routine regprocedure;
begin
  insert into auth.users (id) values (owner_a), (owner_b);
  perform set_config('entrusted_test.owner_a', owner_a::text, true);
  perform set_config('entrusted_test.owner_b', owner_b::text, true);
  foreach routine in array array[
    'public.get_entrusted_workspace(uuid,integer)'::regprocedure,
    'public.save_entrusted_movement(text,uuid,uuid,jsonb,text)'::regprocedure
  ] loop
    if not has_function_privilege('authenticated', routine, 'EXECUTE')
      or has_function_privilege('anon', routine, 'EXECUTE')
      or has_function_privilege('service_role', routine, 'EXECUTE')
      or exists (select 1 from pg_catalog.pg_proc p, lateral aclexplode(p.proacl) acl
        where p.oid = routine and acl.grantee = 0)
      or (select prosecdef from pg_catalog.pg_proc where oid = routine) then
      raise exception 'Unexpected grants or security mode on %', routine;
    end if;
  end loop;
  if has_any_column_privilege('anon', 'finance_private.obligations', 'SELECT, INSERT, UPDATE')
    or has_any_column_privilege('anon', 'finance_private.financial_transactions', 'SELECT, INSERT, UPDATE')
    or has_column_privilege('authenticated', 'finance_private.obligations', 'user_id', 'UPDATE')
    or has_column_privilege('authenticated', 'finance_private.financial_transactions', 'obligation_id', 'UPDATE') then
    raise exception 'Unexpected table privileges';
  end if;
end;
$$;

set local role authenticated;
do $$
declare
  owner_a uuid := current_setting('entrusted_test.owner_a')::uuid;
  owner_b uuid := current_setting('entrusted_test.owner_b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  starts date := (statement_timestamp() at time zone 'Asia/Muscat')::date - 14;
  setup jsonb := '{
    "accounts":[
      {"name":"Bank Nizwa","account_type":"bank","amount_baisa":"1000000"},
      {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"},
      {"name":"Cash","account_type":"cash","amount_baisa":"0"}
    ],
    "obligations":[
      {"kind":"entrusted","counterparty":"Same person","amount_baisa":"200000","account_index":1,"due_on":"2030-01-15"},
      {"kind":"receivable","counterparty":"Same person","amount_baisa":"150000"},
      {"kind":"payable","counterparty":"Same person","amount_baisa":"100000"}
    ],
    "savings":[{"name":"Emergency","amount_baisa":"100000"}]
  }';
  opening_snapshot jsonb;
  result jsonb;
  before_failure jsonb;
  bank_a uuid;
  bank_b uuid;
  cash uuid;
  foreign_account uuid;
  foreign_opening_key uuid;
  opening_key uuid;
  other_kind uuid;
  posted_key uuid := gen_random_uuid();
  initial_id uuid := gen_random_uuid();
  topup_id uuid := gen_random_uuid();
  transfer_id uuid := gen_random_uuid();
  payment_id uuid := gen_random_uuid();
  partial_id uuid := gen_random_uuid();
  full_id uuid := gen_random_uuid();
  foreign_key uuid := gen_random_uuid();
  future_key uuid := gen_random_uuid();
  future_id uuid := gen_random_uuid();
  topup jsonb;
  withdrawal jsonb;
  payment jsonb;
  returned jsonb;
  initial jsonb;
  ledger_version text;
begin
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', owner_b))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(
    (setup - 'obligations' - 'savings') || '{
      "obligations":[{"kind":"entrusted","counterparty":"Correction to zero","amount_baisa":"1","account_index":1}],
      "savings":[]
    }' || jsonb_build_object('opening_date', starts + 1), '0');
  select (a ->> 'id')::uuid into foreign_account
    from jsonb_array_elements(public.get_core_workspace('accounts') -> 'accounts') a where a ->> 'name' = 'Bank Nizwa';
  foreign_opening_key := (public.get_entrusted_workspace() #>> '{arrangements,0,id}')::uuid;

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', owner_a))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(setup || jsonb_build_object('opening_date', starts), '0');
  opening_snapshot := public.get_workspace_setup(true);
  select (a ->> 'id')::uuid into bank_a from jsonb_array_elements(opening_snapshot -> 'accounts') a where a ->> 'name' = 'Bank Nizwa';
  select (a ->> 'id')::uuid into bank_b from jsonb_array_elements(opening_snapshot -> 'accounts') a where a ->> 'name' = 'Bank Muscat';
  select (a ->> 'id')::uuid into cash from jsonb_array_elements(opening_snapshot -> 'accounts') a where a ->> 'name' = 'Cash';
  select (o ->> 'id')::uuid into opening_key from jsonb_array_elements(opening_snapshot -> 'obligations') o where o ->> 'kind' = 'entrusted';
  select (o ->> 'id')::uuid into other_kind from jsonb_array_elements(opening_snapshot -> 'obligations') o where o ->> 'kind' = 'payable';

  result := public.get_entrusted_workspace(opening_key);
  if result #>> '{arrangements,0,opening_baisa}' is distinct from '200000'
    or result #>> '{arrangements,0,outstanding_baisa}' is distinct from '200000'
    or result #>> '{arrangements,0,due_on}' is distinct from '2030-01-15'
    or result ->> 'cash_baisa' is distinct from '1000000'
    or result ->> 'available_baisa' is distinct from '600000'
    or result -> 'transactions' <> '[]'::jsonb then
    raise exception 'Opening arrangement was not carried forward as a cash-neutral baseline';
  end if;

  topup := jsonb_build_object('kind', 'entrusted_top_up', 'destination_account_id', bank_a,
    'description', 'Top-up', 'effective_on', starts + 1, 'amount_baisa', '50000');
  initial := topup || jsonb_build_object('kind', 'entrusted_initial', 'counterparty', 'New owner',
    'effective_on', starts, 'amount_baisa', '10000', 'notes', 'Received');
  withdrawal := jsonb_build_object('kind', 'transfer', 'source_account_id', bank_a, 'destination_account_id', cash,
    'description', 'Withdrawal into tracked cash', 'effective_on', starts + 2, 'amount_baisa', '30000');
  payment := jsonb_build_object('kind', 'entrusted_use', 'source_account_id', cash,
    'description', 'Owner settlement', 'effective_on', starts + 3, 'amount_baisa', '20000', 'authorized', true);
  returned := jsonb_build_object('kind', 'entrusted_return', 'source_account_id', bank_a,
    'description', 'Partial return', 'effective_on', starts + 4, 'amount_baisa', '80000');

  perform pg_temp.expect_entrusted_error('create', opening_key, initial_id, initial, 'PT409');
  perform pg_temp.expect_entrusted_error('edit', opening_key, initial_id, initial, 'PT404');
  perform pg_temp.expect_entrusted_error('void', opening_key, initial_id, '{}', 'PT404');
  perform pg_temp.expect_entrusted_error('create', opening_key, topup_id, topup || '{"amount_baisa":"1.001"}', '22023');
  perform pg_temp.expect_entrusted_error('create', opening_key, topup_id, topup || '{"amount_baisa":"9223372036854775808"}', '22003');
  perform pg_temp.expect_entrusted_error('create', opening_key, topup_id, topup || jsonb_build_object('effective_on', starts - 1), 'P5003');
  perform pg_temp.expect_entrusted_error('create', other_kind, topup_id, topup, 'PT404');
  perform pg_temp.expect_entrusted_error('create', opening_key, topup_id,
    topup || jsonb_build_object('destination_account_id', foreign_account), 'PT404');
  perform pg_temp.expect_entrusted_error('create', opening_key, payment_id, payment - 'authorized', 'P6003');
  perform pg_temp.expect_entrusted_error('create', opening_key, payment_id, payment || '{"authorized":"true"}', 'P6003');
  perform pg_temp.expect_entrusted_error('create', opening_key, transfer_id,
    withdrawal || jsonb_build_object('destination_account_id', bank_a), '22023');
  if public.get_workspace_setup(true) is distinct from opening_snapshot then
    raise exception 'Rejected operations affected the opening snapshot';
  end if;

  perform public.save_entrusted_movement('create', opening_key, topup_id, topup, '1');
  result := public.get_entrusted_workspace(opening_key);
  if result ->> 'cash_baisa' is distinct from '1050000'
    or result ->> 'entrusted_baisa' is distinct from '250000' or result ->> 'available_baisa' is distinct from '600000' then
    raise exception 'Top-up did not adjust account and liability together';
  end if;

  perform public.save_entrusted_movement('create', opening_key, transfer_id, withdrawal, '2');
  result := public.get_entrusted_workspace(opening_key);
  if result ->> 'cash_baisa' is distinct from '1050000'
    or result ->> 'entrusted_baisa' is distinct from '250000'
    or public.get_core_workspace('account', cash) #>> '{accounts,0,current_baisa}' is distinct from '30000' then
    raise exception 'Linked withdrawal incorrectly settled liability or moved the wrong cash';
  end if;
  begin
    perform public.save_core_transaction('void', transfer_id, '{}', '3');
    raise exception 'Core transaction RPC altered a linked transfer';
  exception when sqlstate 'PT404' then null;
  end;

  perform public.save_entrusted_movement('edit', opening_key, transfer_id,
    withdrawal || jsonb_build_object('destination_account_id', bank_b, 'effective_on', starts + 1), '3');
  perform public.save_entrusted_movement('edit', opening_key, transfer_id, withdrawal, '4');
  perform public.save_entrusted_movement('create', opening_key, payment_id, payment, '5');
  result := public.get_entrusted_workspace(opening_key);
  if result ->> 'cash_baisa' is distinct from '1030000'
    or result ->> 'entrusted_baisa' is distinct from '230000' or result ->> 'available_baisa' is distinct from '600000' then
    raise exception 'Authorized settlement did not reduce account and liability equally';
  end if;
  -- A later incoming transfer can restore cash. It must not hide the earlier negative day.
  perform public.save_entrusted_movement('create', opening_key, gen_random_uuid(),
    withdrawal || jsonb_build_object('effective_on', starts + 7), '6');
  before_failure := public.get_entrusted_workspace(opening_key);
  perform pg_temp.expect_entrusted_error('edit', opening_key, transfer_id,
    withdrawal || jsonb_build_object('destination_account_id', bank_b, 'effective_on', starts + 1), 'PT422');
  perform pg_temp.expect_entrusted_error('void', opening_key, transfer_id, '{}', 'PT422');
  perform pg_temp.expect_entrusted_error('create', opening_key, gen_random_uuid(),
    returned || jsonb_build_object('source_account_id', bank_b), 'PT422');
  perform pg_temp.expect_entrusted_error('create', opening_key, gen_random_uuid(),
    returned || '{"amount_baisa":"230001"}', 'P6002');
  if public.get_entrusted_workspace(opening_key) is distinct from before_failure then
    raise exception 'A rejected account or liability change did not roll back';
  end if;

  perform public.save_entrusted_movement('create', opening_key, partial_id, returned, '7');
  result := public.get_entrusted_workspace(opening_key);
  if result #>> '{arrangements,0,outstanding_baisa}' is distinct from '150000'
    or result ->> 'cash_baisa' is distinct from '950000' or result ->> 'available_baisa' is distinct from '600000' then
    raise exception 'Partial return did not reconcile';
  end if;
  before_failure := result;
  perform pg_temp.expect_entrusted_error('opening', opening_key, null, '{"amount_baisa":"49999"}', 'P6002');
  perform pg_temp.expect_entrusted_error('opening', opening_key, null, '{"amount_baisa":"800001"}', 'P5004');
  if public.get_entrusted_workspace(opening_key) is distinct from before_failure then
    raise exception 'Rejected opening correction changed the position';
  end if;
  perform public.save_entrusted_movement('opening', opening_key, null, '{"amount_baisa":"190000"}', '8');
  result := public.get_entrusted_workspace(opening_key);
  if result -> 'transactions' is distinct from before_failure -> 'transactions'
    or result ->> 'cash_baisa' is distinct from '950000' or result ->> 'available_baisa' is distinct from '610000'
    or public.get_workspace_setup(true) #>> '{totals,entrusted}' is distinct from '190000' then
    raise exception 'Opening correction did not keep cash separate from the liability';
  end if;
  perform public.save_entrusted_movement('opening', opening_key, null, '{"amount_baisa":"200000"}', '9');

  perform public.save_entrusted_movement('create', opening_key, full_id,
    returned || jsonb_build_object('effective_on', starts + 5, 'amount_baisa', '150000'), '10');
  result := public.get_entrusted_workspace(opening_key);
  if result #>> '{arrangements,0,status}' is distinct from 'settled'
    or result #>> '{arrangements,0,outstanding_baisa}' is distinct from '0'
    or result ->> 'cash_baisa' is distinct from '800000' or result ->> 'available_baisa' is distinct from '600000' then
    raise exception 'Full return failed to settle or reconcile';
  end if;
  perform pg_temp.expect_entrusted_error('edit', opening_key, topup_id,
    topup || jsonb_build_object('effective_on', starts + 8), 'P6002');
  perform pg_temp.expect_entrusted_error('void', opening_key, topup_id, '{}', 'P6002');
  if public.get_entrusted_workspace(opening_key) is distinct from result then
    raise exception 'Rejected change left a negative intermediate liability or changed the ledger';
  end if;

  perform public.save_entrusted_movement('create', posted_key, initial_id, initial, '11');
  if public.save_entrusted_movement('create', posted_key, initial_id, initial, '11') <> posted_key
    or public.get_workspace_setup() ->> 'data_version' <> '12' then
    raise exception 'Initial receipt retry changed the workspace again';
  end if;
  perform pg_temp.expect_entrusted_error('create', posted_key, initial_id, initial || '{"amount_baisa":"10001"}', 'PT409', '11');
  perform pg_temp.expect_entrusted_error('create', posted_key, gen_random_uuid(), initial, 'PT409');
  perform pg_temp.expect_entrusted_error('create', gen_random_uuid(), initial_id, initial, 'PT409');
  perform pg_temp.expect_entrusted_error('create', gen_random_uuid(), gen_random_uuid(), initial, 'PT409', '11');
  perform pg_temp.expect_entrusted_error('opening', posted_key, null, '{"amount_baisa":"10001"}', 'PT404');
  result := public.get_entrusted_workspace(posted_key);
  if result #>> '{arrangements,0,opening_baisa}' is not null
    or result #>> '{arrangements,0,outstanding_baisa}' is distinct from '10000'
    or result #>> '{arrangements,0,notes}' is distinct from 'Received'
    or result ->> 'cash_baisa' is distinct from '810000' or result ->> 'available_baisa' is distinct from '600000'
    or jsonb_array_length(result -> 'transactions') <> 1
    or (public.get_workspace_setup(true) - 'data_version') is distinct from (opening_snapshot - 'data_version') then
    raise exception 'New receipt was counted twice or changed the opening snapshot';
  end if;

  perform public.save_entrusted_movement('edit', posted_key, initial_id,
    initial || jsonb_build_object('destination_account_id', bank_b, 'effective_on', starts + 1, 'amount_baisa', '11000'), '12');
  result := public.get_entrusted_workspace(posted_key);
  if result #>> '{arrangements,0,account_id}' is distinct from bank_b::text
    or result #>> '{arrangements,0,outstanding_baisa}' is distinct from '11000'
    or public.get_core_workspace('account', bank_b) #>> '{accounts,0,current_baisa}' is distinct from '11000' then
    raise exception 'Initial receipt edit did not update account and liability together';
  end if;
  perform pg_temp.expect_entrusted_error('create', posted_key, gen_random_uuid(),
    returned || jsonb_build_object('effective_on', starts, 'amount_baisa', '1'), 'P6001');
  perform public.save_entrusted_movement('create', posted_key, gen_random_uuid(),
    returned || jsonb_build_object('effective_on', starts + 2, 'amount_baisa', '1000'), '13');
  perform pg_temp.expect_entrusted_error('void', posted_key, initial_id, '{}', 'P6001');
  perform pg_temp.expect_entrusted_error('edit', posted_key, initial_id,
    initial || jsonb_build_object('effective_on', starts + 3), 'P6001');
  select t.id into partial_id from finance_private.financial_transactions t where t.obligation_id = posted_key and t.kind = 'entrusted_return';
  perform public.save_entrusted_movement('void', posted_key, partial_id, '{}', '14');
  perform public.save_entrusted_movement('void', posted_key, initial_id, '{}', '15');
  result := public.get_entrusted_workspace(posted_key);
  if result #>> '{arrangements,0,status}' is distinct from 'voided'
    or result #>> '{arrangements,0,outstanding_baisa}' is distinct from '0'
    or result ->> 'cash_baisa' is distinct from '800000' then raise exception 'Permitted initial receipt void failed'; end if;
  perform pg_temp.expect_entrusted_error('create', posted_key, initial_id, initial, 'PT409', '11');
  perform pg_temp.expect_entrusted_error('create', posted_key, gen_random_uuid(), topup, 'P6001');

  perform public.save_entrusted_movement('create', future_key, future_id,
    initial || jsonb_build_object('effective_on', starts + 15), '16');
  result := public.get_entrusted_workspace(future_key);
  if result #>> '{arrangements,0,status}' is distinct from 'upcoming'
    or result ->> 'cash_baisa' is distinct from '800000'
    or result ->> 'entrusted_baisa' is distinct from '0' then
    raise exception 'Future receipt leaked into current totals';
  end if;
  if exists (select 1 from finance_private.financial_transactions t where t.kind in ('income', 'expense'))
    or (public.get_workspace_setup(true) - 'data_version') is distinct from (opening_snapshot - 'data_version') then
    raise exception 'Entrusted activity affected ordinary totals or opening records';
  end if;
  perform pg_temp.expect_entrusted_error('edit', opening_key, full_id, initial, '22023');
  perform pg_temp.expect_entrusted_error('edit', opening_key, full_id,
    returned || jsonb_build_object('kind', 'entrusted_use', 'effective_on', starts + 5, 'amount_baisa', '150000'), 'P6003');
  perform public.save_entrusted_movement('edit', opening_key, full_id,
    returned || jsonb_build_object('kind', 'entrusted_use', 'effective_on', starts + 5, 'amount_baisa', '150000', 'authorized', true), '17');
  if public.get_core_workspace('transaction', full_id) #>> '{transactions,0,kind}' is distinct from 'entrusted_use'
    or public.get_entrusted_workspace(opening_key) #>> '{arrangements,0,outstanding_baisa}' is distinct from '0' then
    raise exception 'Valid classification correction did not preserve cash and liability';
  end if;
  perform set_config('entrusted_test.initial_id', initial_id::text, true);
  perform set_config('entrusted_test.transfer_id', transfer_id::text, true);

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', owner_b))::text, true);
  result := public.get_entrusted_workspace(opening_key);
  if result -> 'arrangements' <> '[]'::jsonb or result -> 'transactions' <> '[]'::jsonb
    or result ->> 'opening_date' is distinct from (starts + 1)::text
    or public.get_core_workspace('transaction', initial_id) -> 'transactions' <> '[]'::jsonb then
    raise exception 'User B received user A records';
  end if;
  perform pg_temp.expect_entrusted_error('void', posted_key, initial_id, '{}', 'PT404');
  perform pg_temp.expect_entrusted_error('opening', opening_key, null, '{"amount_baisa":"1"}', 'PT404');
  ledger_version := result ->> 'data_version';
  -- A conflicting ledger ID fails after the arrangement insert. Neither write may remain.
  perform pg_temp.expect_entrusted_error('create', foreign_key, initial_id,
    initial || jsonb_build_object('effective_on', starts + 1, 'destination_account_id', foreign_account), '23505');
  if public.get_entrusted_workspace(opening_key) is distinct from result
    or exists (select 1 from finance_private.obligations o where o.id = foreign_key)
    or public.get_workspace_setup() ->> 'data_version' is distinct from ledger_version then
    raise exception 'Failed initial receipt left a partially created arrangement';
  end if;
  begin
    insert into finance_private.financial_transactions
      (id, user_id, kind, amount_baisa, effective_on, description, source_account_id, obligation_id)
    values (gen_random_uuid(), owner_b, 'entrusted_return', 1, starts + 1, 'Cross-owner fixture', foreign_account, opening_key);
    raise exception 'Same-owner obligation FK accepted a foreign arrangement';
  exception when foreign_key_violation then null;
  end;
  perform public.save_entrusted_movement('opening', foreign_opening_key, null, '{"amount_baisa":"0"}', ledger_version);
  result := public.get_entrusted_workspace(foreign_opening_key);
  if result #>> '{arrangements,0,opening_baisa}' is distinct from '0'
    or result -> 'transactions' <> '[]'::jsonb or result ->> 'cash_baisa' is distinct from '1000000' then
    raise exception 'A zero opening correction posted a cash movement or removed the opening record';
  end if;
  perform public.save_entrusted_movement('create', foreign_key, gen_random_uuid(),
    initial || jsonb_build_object('effective_on', starts + 1, 'destination_account_id', foreign_account), '2');
  select (c ->> 'id')::uuid into other_kind
    from jsonb_array_elements(public.get_core_workspace('categories') -> 'categories') c
    where c ->> 'kind' = 'expense' limit 1;
  perform public.save_core_transaction('create', gen_random_uuid(), jsonb_build_object(
    'kind', 'expense', 'source_account_id', foreign_account, 'category_id', other_kind,
    'effective_on', starts + 1, 'amount_baisa', '5000', 'description', 'Personal spending'), '3');
  result := public.get_entrusted_workspace(foreign_key);
  if result ->> 'entrusted_baisa' is distinct from '10000' or result ->> 'cash_baisa' is distinct from '1005000'
    or result ->> 'available_baisa' is distinct from '995000' then
    raise exception 'An ordinary expense incorrectly settled entrusted funds';
  end if;
  perform set_config('request.jwt.claims', (claims || '{"is_anonymous":true}' || jsonb_build_object('sub', owner_b))::text, true);
  begin
    perform public.get_entrusted_workspace();
    raise exception 'Supabase anonymous session was accepted';
  exception when insufficient_privilege then null;
  end;
end;
$$;

reset role;
do $$
begin
  if (select count(*) from finance_private.transaction_revisions
      where transaction_id = current_setting('entrusted_test.transfer_id')::uuid) <> 2
    or (select count(*) from finance_private.transaction_revisions
      where transaction_id = current_setting('entrusted_test.initial_id')::uuid) <> 2 then
    raise exception 'Expected before-images for successful edits and voids only';
  end if;
end;
$$;

set local role anon;
do $$
begin
  begin
    perform public.get_entrusted_workspace();
    raise exception 'Anonymous read was accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_entrusted_movement('void', gen_random_uuid(), gen_random_uuid(), '{}', '0');
    raise exception 'Anonymous write was accepted';
  exception when insufficient_privilege then null;
  end;
end;
$$;

rollback;
select 'Entrusted money acceptance checks passed' as verification;
